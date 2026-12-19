#!/usr/bin/env node
/**
 * AI Radio - local ACE Music catalog importer (round 3).
 *
 * Reproducible, idempotent operator script. It selects COMPLETED local ACE
 * Music outputs (on disk under ~/.local/share/acemusic/outputs/versions),
 * builds clean English catalog metadata from the actual generated plan,
 * transcodes audio once into the media-worker store (.m4a for CDN and .opus
 * for the player/store), then upserts available tracks in Postgres using
 * deterministic UUIDv5 ids derived from the ACE version id.
 *
 * Commands:
 *   plan     Freeze/select the initial 500-track manifest (idempotent).
 *   stage    Transcode selected tracks to CDN m4a + audio store opus.
 *   apply    Atomically insert/update selected tracks in Postgres.
 *   run      plan + stage + apply (the normal first import).
 *   top-up   Select newly completed/unimported tracks within capacity headroom,
 *            stage and apply them, and append them to the manifest.
 *   verify   Check DB/file/HTTP invariants and write an evidence report.
 *   status   Print a short manifest/DB status summary.
 *
 * No secrets are printed. DB credentials are taken from the environment
 * (AI_RADIO_DATABASE_URL / DATABASE_URL or POSTGRES_*) with a local Docker
 * fallback for this dev workspace. See tmp/ai-radio/round3-catalog/OPERATIONS.md.
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import os from 'node:os';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { spawn, execFileSync } from 'node:child_process';

const require = createRequire(new URL('../../service/package.json', import.meta.url));
const { Client } = require('pg');

const __filename = fileURLToPath(import.meta.url);
const SCRIPT_DIR = path.dirname(__filename);
const PRODUCT_ROOT = path.resolve(SCRIPT_DIR, '../..');
const REPO_ROOT = path.resolve(PRODUCT_ROOT, '../..');
const DATA_ROOT = path.join(PRODUCT_ROOT, 'media-worker', 'data');
const CDN_DIR = path.join(DATA_ROOT, 'cdn', 'tracks');
const AUDIO_DIR = path.join(DATA_ROOT, 'audio', 'tracks');
const DEFAULT_MANIFEST = path.join(REPO_ROOT, 'tmp', 'ai-radio', 'round3-catalog', 'manifest.json');
const DEFAULT_REPORT = path.join(REPO_ROOT, 'tmp', 'ai-radio', 'round3-catalog', 'verification.json');
const DEFAULT_ACE_DIR = process.env.AI_RADIO_ACE_VERSIONS_DIR || path.join(os.homedir(), '.local', 'share', 'acemusic', 'outputs', 'versions');
const DEFAULT_STATION_SLUG = 'midnight-fm';
const STATION_ID_FALLBACK = 'b4d47794-f95f-4abf-a6f2-6fbc0bf6236e';
const CATALOG_VERSION = 'round3-local-ace-v1';
const UUID_NAMESPACE = '6f1d4a2c-7b8e-5d39-9b1a-3c5e7f902468';
const MIN_SOURCE_SECONDS = 150;
const SOURCE_SAMPLE_RATE = 48000;
const SOURCE_CHANNELS = 2;
const SOURCE_BYTES_PER_FRAME = 8;
const SOURCE_BYTES_PER_SECOND = SOURCE_SAMPLE_RATE * SOURCE_BYTES_PER_FRAME;
const TARGET_SYSTEM = 'assets/audio/system';

const INITIAL_QUOTAS = {
  tipsy_rnb: 68,
  retro_jazz_cafe: 55,
  afternoon_neosoul: 53,
  retro_synthpop_night: 53,
  sunset_city_folk: 52,
  sunset_dream_pop: 49,
  afternoon_study_instrumental: 46,
  afternoon_citypop: 43,
  midnight_guitar_ballad: 23,
  rainy_night_city_folk: 21,
  late_night_study_lofi: 20,
  late_night_synthwave: 14,
  violin_traumerei: 3,
};
const INITIAL_TOTAL = Object.values(INITIAL_QUOTAS).reduce(function (a, b) { return a + b; }, 0);
if (INITIAL_TOTAL !== 500) throw new Error('INITIAL_QUOTAS must total 500, got ' + INITIAL_TOTAL);

const ARRANGEMENTS = {
  '木质温暖编曲': { key: 'warm-wood', clause: ', framed by a warm, woody arrangement', tag: 'arrangement:warm-woody' },
  '午夜现场感': { key: 'midnight-live', clause: ', carrying a midnight live-session feel', tag: 'arrangement:midnight-live' },
  '微光版': { key: 'faint-light', clause: ', glowing with a soft, low-light shimmer', tag: 'arrangement:soft-glow' },
  '空灵混响氛围': { key: 'airy-reverb', clause: ', washed in an airy, reverb-soaked atmosphere', tag: 'arrangement:airy-reverb' },
  '慢板松弛律动': { key: 'slow-laidback', clause: ', moving in a slow, laid-back groove', tag: 'arrangement:slow-laidback' },
};

// Controlled vocabulary: every facet tag below is one of these values. Detail
// tags (no prefix) come from DETAIL_VOCAB. All values are lowercase ASCII.
const FACET_VOCAB = {
  mood: [
    'relaxed', 'romantic', 'intimate', 'warm', 'tipsy', 'nostalgic', 'content', 'mellow',
    'confident', 'glamorous', 'gentle', 'wistful', 'tender', 'dreamy', 'serene', 'calm',
    'healing', 'peaceful', 'sunny', 'upbeat', 'playful', 'bright', 'quiet', 'comforting',
    'reflective', 'melancholic', 'cozy', 'focused', 'nocturnal', 'romantic', 'hopeful',
  ],
  scene: [
    'evening', 'date-night', 'lounge', 'dusk', 'cafe', 'afternoon', 'window-seat', 'daytime',
    'unwind', 'city-night', 'neon-lit', 'night-drive', 'sunset', 'commute-home', 'city-walk',
    'daydream', 'study', 'focus', 'city-stroll', 'downtown', 'late-night', 'home', 'solitude',
    'rainy-night', 'rain', 'lamp-light', 'window', 'neon', 'night-city', 'recital', 'concert-hall',
  ],
  genre: [
    'rnb', 'rhythm-and-blues', 'neo-soul', 'jazz-pop', 'retro-pop', 'synth-pop',
    'retro-synth-pop', 'city-folk', 'folk', 'dream-pop', 'study-instrumental',
    'acoustic-instrumental', 'piano', 'city-pop', 'pop', 'acoustic-folk', 'folk-ballad',
    'lo-fi', 'instrumental', 'synthwave', 'ambient-synthwave', 'ambient', 'classical', 'violin',
  ],
  energy: [
    'low', 'mellow', 'gentle', 'medium-low', 'medium', 'medium-high', 'high',
  ],
  voice: [
    'soft-female-vocal', 'female', 'warm-male-vocal', 'male', 'warm-vocal',
    'magnetic-male-vocal', 'gentle-female-vocal', 'airy-female-vocal',
    'low-gentle-male-vocal', 'soft-tender-female-vocal', 'languid-female-vocal', 'dreamy-vocal', 'instrumental',
  ],
  language: ['en', 'zh', 'zxx'],
  arrangement: ['warm-woody', 'midnight-live', 'soft-glow', 'airy-reverb', 'slow-laidback'],
};
const DETAIL_VOCAB = new Set([
  'rnb', 'rhythm-and-blues', 'soft-female-vocals', 'female-vocal', 'electric-piano', 'silky',
  'laid-back', 'tipsy', 'evening', 'relaxed', 'warm', 'romantic', 'late-evening', 'date-night',
  'jazz-pop', 'cafe', 'warm-male-vocals', 'male-vocal', 'afternoon', 'retro', 'coffee-shop',
  'cozy', 'window-seat', 'neo-soul', 'warm-vocals', 'electric-guitar', 'rhodes', 'mellow-groove',
  'analog-warmth', 'unhurried', 'synth-pop', 'retro-synth-pop', 'neon', 'city-night', 'vintage-synth',
  'night-drive', 'eighties', 'city-folk', 'folk', 'sunset', 'golden-hour', 'twilight',
  'storytelling', 'golden-sky', 'breeze', 'dream-pop', 'shimmering-guitars', 'analog-pads',
  'guitars', 'hazy', 'sunset-glow', 'instrumental', 'study-music', 'acoustic-guitar', 'piano',
  'delicate-piano', 'soft-guitar', 'healing', 'calm', 'city-pop', 'city-stroll', 'groovy-bass',
  'synth', 'summery', 'daytime', 'sunny-afternoon', 'acoustic-guitar', 'warm-harmonies',
  'male-vocal', 'midnight', 'acoustic-ballad', 'intimate', 'singer-songwriter', 'rain', 'window',
  'warm-lamp', 'comfort', 'female-vocal', 'night', 'city', 'lofi', 'vinyl-crackle', 'light-rain',
  'vinyl-noise', 'late-night', 'focus', 'synthwave', 'ambient', 'neon', 'pulse', 'atmospheric',
  'dreamy-vocals', 'night-city', 'violin', 'solo-violin', 'classical', 'reverie', 'acoustic',
  'lyrical', 'strings', 'instrumental', 'lo-fi', 'gentle', 'cozy',
]);

const FAMILIES = [
  {
    key: 'tipsy_rnb',
    core: '微醺傍晚 R&B 旋律，松弛节拍与丝滑电钢琴',
    expectedDescriptor: '柔和女声 vocal',
    language: 'zh',
    vocalStyle: 'soft female vocal',
    titleAdj: ['Velvet', 'Silky', 'Amber', 'Mellow', 'Warm', 'Smooth', 'Honeyed', 'Dusky', 'Soft', 'Slow', 'Golden', 'Satin', 'Plum', 'Candlelit', 'Smoky', 'Cozy', 'Wistful', 'Tender', 'Lazy', 'Liquid', 'Crimson', 'Blushing'],
    titleNoun: ['Afterglow', 'Rhythm', 'Groove', 'Evening', 'Rendezvous', 'Lounge', 'Pulse', 'Swing', 'Sway', 'Glow', 'Mood', 'Nightcap', 'Reverie', 'Hush', 'Ember', 'Serenade', 'Rhyme', 'Whisper', 'Nocturne', 'Sigh', 'Dream', 'Corner', 'Twilight', 'Velour'],
    moods: ['relaxed', 'romantic', 'intimate', 'warm', 'tipsy'],
    scenes: ['evening', 'date-night', 'lounge', 'dusk'],
    genres: ['rnb', 'rhythm-and-blues'],
    energy: ['low', 'mellow'],
    voce: ['soft-female-vocal', 'female'],
    details: ['rnb', 'rhythm-and-blues', 'soft-female-vocals', 'female-vocal', 'electric-piano', 'silky', 'laid-back', 'tipsy', 'relaxed', 'warm', 'romantic', 'late-evening', 'date-night'],
    subjects: [
      'A relaxed late-evening R&B melody',
      'A tipsy dusk R&B tune',
      'A warm evening R&B groove',
      'A mellow after-hours R&B song',
      'An intimate evening R&B number',
      'A smooth twilight R&B melody',
      'A softly glowing evening R&B tune',
      'A laid-back evening R&B groove',
    ],
    verbs: [
      'rides a relaxed beat and silky electric piano',
      'leans on a loose, laid-back beat and silky electric piano',
      'drifts over a relaxed groove and silky electric piano',
      'sways on a slow beat with silky electric piano',
      'rests on a gentle beat and smooth electric piano',
      'unfolds over an unhurried beat and silky electric piano',
    ],
    endings: [
      'with soft female vocals at their most inviting',
      'with soft female vocals floating through the mix',
      'with soft female vocals keeping the mood tender',
      'with soft female vocals warm against the keys',
      'with soft female vocals curling around the groove',
    ],
  },
  {
    key: 'retro_jazz_cafe',
    core: '温暖复古爵士流行，咖啡馆窗边的松弛午后节奏',
    expectedDescriptor: '温暖男声 vocal',
    language: 'zh',
    vocalStyle: 'warm male vocal',
    titleAdj: ['Copper', 'Amber', 'Velvet', 'Maple', 'Golden', 'Mellow', 'Warm', 'Brushed', 'Vintage', 'Afternoon', 'Sunday', 'Corner', 'Honeyed', 'Cinnamon', 'Cream', 'Soft', 'Lazy', 'Old-World', 'Window', 'Brick', 'Pastel', 'Sepia'],
    titleNoun: ['Swing', 'Serenade', 'Afternoon', 'Coffee', 'Jazz', 'Waltz', 'Lounge', 'Glow', 'Cafe', 'Bossa', 'Rhythm', 'Tempo', 'Sonata', 'Blend', 'Sunday', 'Chatter', 'Table', 'Breeze', 'Pause', 'Portrait', 'Postcard', 'Song', 'Window', 'Lullaby'],
    moods: ['warm', 'nostalgic', 'relaxed', 'content'],
    scenes: ['cafe', 'afternoon', 'window-seat'],
    genres: ['jazz-pop', 'retro-pop'],
    energy: ['low', 'gentle'],
    voce: ['warm-male-vocal', 'male'],
    details: ['jazz-pop', 'cafe', 'warm-male-vocals', 'male-vocal', 'afternoon', 'retro', 'relaxed', 'coffee-shop', 'cozy', 'window-seat'],
    subjects: [
      'A warm retro jazz-pop tune',
      'A vintage-flavored jazz-pop melody',
      'A cozy retro jazz-pop number',
      'A relaxed afternoon jazz-pop song',
      'A mellow vintage jazz-pop groove',
      'A warm cafe-window jazz-pop tune',
    ],
    verbs: [
      'lingers over a relaxed afternoon rhythm',
      'swings on a laid-back afternoon rhythm',
      'unwinds with a relaxed afternoon pulse',
      'breezes through a relaxed afternoon groove',
      'settles into a mellow afternoon rhythm',
    ],
    endings: [
      'with warm male vocals by the cafe window',
      'with warm male vocals drifting past the window seat',
      'with warm male vocals softening the afternoon',
      'with warm male vocals wrapped around the cafe glow',
      'with warm male vocals easing into the afternoon',
    ],
  },
  {
    key: 'afternoon_neosoul',
    core: 'Warm afternoon neo-soul groove, mellow electric guitar and Rhodes',
    expectedDescriptor: 'warm vocal vocal',
    language: 'en',
    vocalStyle: 'warm vocal',
    titleAdj: ['Warm', 'Amber', 'Mellow', 'Golden', 'Velvet', 'Honey', 'Sunlit', 'Smooth', 'Slow', 'Soft', 'Lazy', 'Sweet', 'Muted', 'Afternoon', 'Cocoa', 'Butter', 'Analog', 'Easy', 'Gentle', 'Hazy', 'Sunday', 'Oak'],
    titleNoun: ['Soul', 'Groove', 'Stride', 'Glow', 'Pocket', 'Shuffle', 'Afternoon', 'Rhodes', 'Keys', 'Sunlight', 'Reverie', 'Swing', 'Way', 'Heart', 'Motion', 'Bloom', 'Phrase', 'Drift', 'Warmth', 'Cadence', 'Honey', 'Room', 'Easy', 'Light'],
    moods: ['mellow', 'warm', 'relaxed', 'content'],
    scenes: ['afternoon', 'daytime', 'unwind'],
    genres: ['neo-soul', 'rnb'],
    energy: ['mellow', 'low'],
    voce: ['warm-vocal'],
    details: ['neo-soul', 'warm-vocals', 'electric-guitar', 'rhodes', 'mellow-groove', 'afternoon', 'analog-warmth', 'unhurried', 'warm', 'relaxed'],
    subjects: [
      'An unhurried afternoon neo-soul groove',
      'A warm afternoon neo-soul melody',
      'A mellow afternoon neo-soul tune',
      'A sunlit neo-soul groove',
      'A gently swaying neo-soul number',
      'A laid-back afternoon neo-soul song',
    ],
    verbs: [
      'lets mellow electric guitar trade lines with warm Rhodes',
      'pairs mellow electric guitar with glowing Rhodes chords',
      'rides a slow swing of mellow electric guitar and warm Rhodes',
      'moves on a relaxed pocket of electric guitar and Rhodes',
      'leans into mellow electric guitar and warm Rhodes textures',
    ],
    endings: [
      'with warm vocals settling in for the long afternoon',
      'with warm vocals riding the unhurried groove',
      'with warm vocals keeping everything easy and close',
      'with warm vocals wrapped in the soft Rhodes glow',
      'with warm vocals drifting over the electric guitar',
    ],
  },
  {
    key: 'retro_synthpop_night',
    core: '80 年代复古合成器流行，霓虹初上的城市夜景氛围',
    expectedDescriptor: '磁性男声 vocal',
    language: 'zh',
    vocalStyle: 'magnetic male vocal',
    titleAdj: ['Neon', 'Midnight', 'Chrome', 'Electric', 'Violet', 'Crimson', 'Digital', 'Retro', 'After-Dark', 'Polaroid', 'Cassette', 'Laser', 'Cobalt', 'Sunset', 'Ghost', 'Arcade', 'Night', 'Pink', 'Turbo', 'Starlight', 'Silver', 'Velvet'],
    titleNoun: ['Drive', 'Skyline', 'Circuit', 'Avenue', 'Heartbeat', 'Mirage', 'Pulse', 'Arcade', 'Boulevard', 'Signal', 'Echo', 'Spark', 'Dream', 'Movie', 'Lights', 'Run', 'Night', 'Paradise', 'Static', 'Reflection', 'Rendezvous', 'Overdrive', 'Glow', 'Horizon'],
    moods: ['nostalgic', 'confident', 'glamorous'],
    scenes: ['city-night', 'neon-lit', 'night-drive'],
    genres: ['synth-pop', 'retro-synth-pop'],
    energy: ['medium-high', 'high'],
    voce: ['magnetic-male-vocal', 'male'],
    details: ['synth-pop', 'retro-synth-pop', 'neon', 'city-night', 'male-vocal', 'vintage-synth', 'night-drive', 'eighties', 'nostalgic'],
    subjects: [
      'An 80s retro synth-pop anthem',
      'A neon-lit retro synth-pop groove',
      'A vintage synth-pop night drive',
      'An after-dark 80s synth-pop tune',
      'A glowing retro synth-pop melody',
      'A city-night synth-pop number',
    ],
    verbs: [
      'cruises through neon-washed city nightscapes',
      'pulses through a neon-lit downtown skyline',
      'glows with neon city energy after dark',
      'rolls through electric night streets',
      'sparkles across a neon city night',
    ],
    endings: [
      'with magnetic male vocals leading the charge',
      'with magnetic male vocals cutting through the neon',
      'with magnetic male vocals at the heart of the night',
      'with magnetic male vocals carrying the after-dark hook',
      'with magnetic male vocals riding the synth pulse',
    ],
  },
  {
    key: 'sunset_city_folk',
    core: '日落黄昏城市民谣，橘色晚霞与归途微风，温柔叙事感',
    expectedDescriptor: '温柔女声 vocal',
    language: 'zh',
    vocalStyle: 'gentle female vocal',
    titleAdj: ['Amber', 'Golden', 'Sunset', 'Tangerine', 'Dusk', 'Warm', 'Wandering', 'Homeward', 'Gentle', 'Quiet', 'Evening', 'Fading', 'Honey', 'Soft', 'Long', 'Slow', 'Painted', 'Copper', 'Twilight', 'Orange', 'Breezy', 'Tender'],
    titleNoun: ['Breeze', 'Skyline', 'Sidewalk', 'Rooftop', 'Avenue', 'Postcard', 'Lantern', 'Evening', 'Sunset', 'Road', 'Window', 'Journey', 'Horizon', 'Dusk', 'Light', 'Story', 'Return', 'Twilight', 'Walk', 'Home', 'Distance', 'Glow', 'Daydream', 'Path'],
    moods: ['gentle', 'warm', 'wistful', 'tender'],
    scenes: ['sunset', 'dusk', 'commute-home', 'city-walk'],
    genres: ['city-folk', 'folk'],
    energy: ['low', 'gentle'],
    voce: ['gentle-female-vocal', 'female'],
    details: ['city-folk', 'folk', 'sunset', 'golden-hour', 'twilight', 'storytelling', 'female-vocal', 'golden-sky', 'breeze', 'warm', 'wistful'],
    subjects: [
      'A gentle sunset city-folk song',
      'A warm dusk city-folk melody',
      'A soft evening city-folk tune',
      'A tender orange-sky city-folk ballad',
      'A breezy sunset city-folk number',
      'A wistful dusk city-folk song',
    ],
    verbs: [
      'follows the orange glow of a fading sunset',
      'walks home through an orange twilight breeze',
      'drifts along the warm current of an evening breeze',
      'moves through the amber light of a setting sun',
      'settles into the soft hush of dusk',
    ],
    endings: [
      'with gentle female vocals telling a tender story',
      'with gentle female vocals warm against the evening air',
      'with gentle female vocals unfolding the story softly',
      'with gentle female vocals glowing in the sunset',
      'with gentle female vocals riding the homeward breeze',
    ],
  },
  {
    key: 'sunset_dream_pop',
    core: 'Sunset dream pop with shimmering guitars and warm analog pads',
    expectedDescriptor: 'airy female vocal',
    language: 'en',
    vocalStyle: 'airy female vocal',
    titleAdj: ['Hazy', 'Velvet', 'Shimmering', 'Pastel', 'Sunset', 'Dreaming', 'Faded', 'Soft-Focus', 'Golden', 'Lilac', 'Coral', 'Misty', 'Luminous', 'Slow', 'Pink', 'Amber', 'Twilight', 'Candy', 'Glass', 'Feather', 'Peach', 'Honey'],
    titleNoun: ['Daydream', 'Afterglow', 'Mirage', 'Horizon', 'Haze', 'Reverie', 'Skyline', 'Glow', 'Tide', 'Cloud', 'Bloom', 'Drift', 'Cinema', 'Sorbet', 'Sunset', 'Waves', 'Memory', 'Light', 'Lullaby', 'Echo', 'Kaleidoscope', 'Dream', 'Blush', 'Float'],
    moods: ['dreamy', 'warm', 'nostalgic', 'serene'],
    scenes: ['sunset', 'dusk', 'daydream'],
    genres: ['dream-pop'],
    energy: ['medium-low', 'gentle'],
    voce: ['airy-female-vocal', 'female'],
    details: ['dream-pop', 'shimmering-guitars', 'analog-pads', 'guitars', 'hazy', 'female-vocal', 'sunset', 'sunset-glow', 'dreamy', 'warm'],
    subjects: [
      'A hazy sunset dream-pop track',
      'A shimmering sunset dream-pop melody',
      'A soft-focus dream-pop daydream',
      'A glowing dream-pop tune at dusk',
      'A warm analog dream-pop reverie',
      'A floating sunset dream-pop song',
    ],
    verbs: [
      'shimmers on bright guitars and warm analog pads',
      'drifts on ringing guitars and soft analog pads',
      'glows with lush guitars and warm analog pads',
      'hovers on shimmering guitars and hazy analog pads',
      'breathes through shimmering guitars and warm analog pads',
    ],
    endings: [
      'with airy female vocals floating on top',
      'with airy female vocals dissolving into the haze',
      'with airy female vocals soft as the fading light',
      'with airy female vocals carried on the warm drift',
      'with airy female vocals glowing at the edge of dusk',
    ],
  },
  {
    key: 'afternoon_study_instrumental',
    core: '轻盈治愈系午后自习器乐，柔和木吉他与细腻钢琴',
    expectedDescriptor: '',
    language: 'zxx',
    vocalStyle: 'instrumental',
    inst: true,
    titleAdj: ['Quiet', 'Soft', 'Gentle', 'Sunlit', 'Amber', 'Afternoon', 'Page', 'Window', 'Warm', 'Light', 'Pencil', 'Paper', 'Linen', 'Honey', 'Calm', 'Dusty', 'Golden', 'Little', 'Slow', 'Sunday', 'Open', 'Folded'],
    titleNoun: ['Etude', 'Prelude', 'Pages', 'Notebook', 'Piano', 'Guitar', 'Window', 'Afternoon', 'Desk', 'Sunbeam', 'Sketch', 'Margin', 'Chapter', 'Ink', 'Bloom', 'Hush', 'Reverie', 'Lesson', 'Footnote', 'Breeze', 'Draft', 'Quietude', 'Cadence', 'Study'],
    moods: ['calm', 'gentle', 'healing', 'peaceful'],
    scenes: ['afternoon', 'study', 'focus'],
    genres: ['study-instrumental', 'acoustic-instrumental', 'piano'],
    energy: ['low', 'gentle'],
    voce: ['instrumental'],
    details: ['instrumental', 'study-music', 'acoustic-guitar', 'piano', 'delicate-piano', 'soft-guitar', 'healing', 'afternoon', 'calm', 'gentle', 'acoustic'],
    subjects: [
      'A light, healing afternoon study instrumental',
      'A gentle afternoon study instrumental',
      'A soft afternoon study piece',
      'A calm instrumental for a studious afternoon',
      'A warm afternoon study melody',
      'A soothing afternoon study tune',
    ],
    verbs: [
      'pairs soft acoustic guitar with delicate piano',
      'weaves gentle acoustic guitar around delicate piano',
      'lets soft acoustic guitar and delicate piano share the room',
      'unfolds with delicate piano and soft acoustic guitar',
      'rests on tender acoustic guitar and fine piano',
    ],
    endings: [
      'made for quiet focus in the afternoon light',
      'with plenty of room to read, write, and breathe',
      'at an easy pace that never distracts',
      'leaving space for calm concentration',
      'with a light touch that keeps the mind at ease',
    ],
  },
  {
    key: 'afternoon_citypop',
    core: '午后阳光 City Pop，律动贝斯与清爽合成器，城市漫步感',
    expectedDescriptor: '慵懒女声 vocal',
    language: 'zh',
    vocalStyle: 'languid female vocal',
    titleAdj: ['Sunny', 'Breezy', 'Neon', 'Pastel', 'Coral', 'Peach', 'Turquoise', 'Golden', 'Sunday', 'Afternoon', 'City', 'Seaside', 'Retro', 'Bright', 'Soda', 'Velvet', 'Disco', 'Rooftop', 'Metro', 'Palm', 'Citrus', 'Tangerine'],
    titleNoun: ['Promenade', 'Stroll', 'Avenue', 'Boulevard', 'Weekend', 'Daydream', 'Drive', 'Postcard', 'Sunset', 'Skyline', 'Walk', 'Radio', 'Carousel', 'Fizz', 'Harbor', 'Arcade', 'Parade', 'Holiday', 'Cafe', 'Soda', 'Glamour', 'Rhapsody', 'Breeze', 'Street'],
    moods: ['sunny', 'upbeat', 'playful', 'bright'],
    scenes: ['afternoon', 'city-stroll', 'downtown'],
    genres: ['city-pop', 'pop'],
    energy: ['medium'],
    voce: ['languid-female-vocal', 'female'],
    details: ['city-pop', 'city-stroll', 'groovy-bass', 'synth', 'summery', 'daytime', 'sunny-afternoon', 'female-vocal', 'sunny', 'upbeat'],
    subjects: [
      'A sunny afternoon City Pop tune',
      'A bright sunlit City Pop groove',
      'A breezy daytime City Pop song',
      'A cheerful afternoon City Pop melody',
      'A polished City Pop stroll',
      'A warm afternoon City Pop number',
    ],
    verbs: [
      'cruises on a groovy bassline and crisp synths',
      'rolls on a bouncing bassline and bright synth hooks',
      'skips along a groovy bass and clean synth lines',
      'swings on a lively bass groove and sparkling synths',
      'glides on a warm bassline and refreshing synth chords',
    ],
    endings: [
      'with languid female vocals taking a sunny city stroll',
      'with languid female vocals brightening the afternoon',
      'with languid female vocals cool over the city beat',
      'with languid female vocals breezing through the downtown air',
      'with languid female vocals riding the bright bassline',
    ],
  },
  {
    key: 'midnight_guitar_ballad',
    core: '深夜木吉他弹唱，安静陪伴感与温暖和声',
    expectedDescriptor: '低沉温柔男声 vocal',
    language: 'zh',
    vocalStyle: 'low gentle male vocal',
    titleAdj: ['Midnight', 'Quiet', 'Low', 'Gentle', 'Hushed', 'Amber', 'Lamplight', 'Slow', 'Night', 'Warm', 'Simple', 'Soft', 'Late', 'Lonesome', 'Dusky', 'Tender', 'Bare', 'Wooden', 'Velvet', 'Fireside', 'Patient', 'Steady'],
    titleNoun: ['Strings', 'Guitar', 'Hour', 'Room', 'Ballad', 'Whisper', 'Chorus', 'Lullaby', 'Ember', 'Promise', 'Companion', 'Reverie', 'Hymn', 'Notebook', 'Melody', 'Doorway', 'Porch', 'Lamplight', 'Confession', 'Home', 'Sigh', 'Rest', 'Air', 'Echo'],
    moods: ['quiet', 'tender', 'comforting', 'reflective'],
    scenes: ['late-night', 'home', 'solitude'],
    genres: ['acoustic-folk', 'folk-ballad'],
    energy: ['low'],
    voce: ['low-gentle-male-vocal', 'male'],
    details: ['acoustic-guitar', 'warm-harmonies', 'male-vocal', 'midnight', 'acoustic-ballad', 'intimate', 'singer-songwriter', 'male-vocal', 'quiet', 'folk'],
    subjects: [
      'A quiet late-night acoustic guitar ballad',
      'A tender midnight acoustic guitar song',
      'A hushed late-night guitar melody',
      'A warm acoustic-guitar ballad after midnight',
      'A soft midnight guitar tune',
      'A low-lit late-night acoustic song',
    ],
    verbs: [
      'lets a lone acoustic guitar hold the quiet company',
      'glows around a warm acoustic guitar and gentle harmony',
      'rests on soft acoustic guitar and warm backing harmonies',
      'unfolds with unhurried acoustic guitar and tender harmonies',
      'keeps close with a gentle acoustic guitar and warm harmony',
    ],
    endings: [
      'while low gentle male vocals offer steady comfort',
      'while low gentle male vocals keep the night company',
      'while low gentle male vocals settle in like an old friend',
      'while low gentle male vocals warm the quiet room',
      'while low gentle male vocals drift through the late hour',
    ],
  },
  {
    key: 'rainy_night_city_folk',
    core: '雨夜城市民谣，窗外细雨与暖黄台灯，治愈系抒情旋律',
    expectedDescriptor: '轻柔女声 vocal',
    language: 'zh',
    vocalStyle: 'soft tender female vocal',
    titleAdj: ['Rainy', 'Window', 'Amber', 'Gentle', 'Blue', 'Quiet', 'Glass', 'Silvery', 'Hushed', 'Warm', 'Tender', 'Midnight', 'Faint', 'Soft', 'Lamplight', 'Drizzling', 'Misty', 'Evening', 'City', 'Pale', 'Glowing', 'Little'],
    titleNoun: ['Lamp', 'Rain', 'Sidewalk', 'Window', 'Umbrella', 'Puddle', 'Avenue', 'Glow', 'Ballad', 'Elegy', 'Whisper', 'Rooftop', 'Streetlight', 'Downpour', 'Drizzle', 'Dusk', 'Echo', 'Lullaby', 'Melody', 'Reflection', 'Hush', 'Coat', 'Home', 'Dream'],
    moods: ['melancholic', 'healing', 'tender', 'calm'],
    scenes: ['rainy-night', 'rain', 'lamp-light', 'window'],
    genres: ['city-folk', 'folk-ballad'],
    energy: ['low'],
    voce: ['soft-tender-female-vocal', 'female'],
    details: ['rain', 'window', 'warm-lamp', 'comfort', 'female-vocal', 'night', 'city', 'city-folk', 'folk', 'healing', 'tender'],
    subjects: [
      'A rainy-night city-folk ballad',
      'A soft city-folk tune for a wet night',
      'A tender rainy-night folk melody',
      'A warm city-folk song on a drizzly evening',
      'A gentle rainy-window folk tune',
      'A quiet rainy-night city-folk song',
    ],
    verbs: [
      'watches fine rain fall past a warm yellow lamp',
      'sits by a yellow lamp while drizzle traces the window',
      'glows beneath a warm lamp as the rain keeps falling',
      'drifts beside a window lamp in the soft night rain',
      'keeps company with a warm lamp and the patter of rain',
    ],
    endings: [
      'with soft tender female vocals offering a healing melody',
      'with soft tender female vocals soothing the wet night',
      'with soft tender female vocals warm against the window',
      'with soft tender female vocals carrying a quiet comfort',
      'with soft tender female vocals glowing by the lamp',
    ],
  },
  {
    key: 'late_night_study_lofi',
    core: '深夜自习 Lo-Fi，温暖电钢琴、黑胶底噪与轻微雨声',
    expectedDescriptor: '',
    language: 'zxx',
    vocalStyle: 'instrumental',
    inst: true,
    titleAdj: ['Late-Night', 'Mellow', 'Dusty', 'Warm', 'Soft', 'Study', 'Vinyl', 'Rainy', 'Static', 'Amber', 'Quiet', 'Tape', 'Hazy', 'Cozy', 'Slow', 'Drowsy', 'Candlelight', 'Night', 'Midnight', 'Soft-Focus', 'Paper', 'Lamplight'],
    titleNoun: ['Notebook', 'Loops', 'Static', 'Rain', 'Desk', 'Pages', 'Hiss', 'Vinyl', 'Afterglow', 'Session', 'Focus', 'Drift', 'Piano', 'Tape', 'Room', 'Lamp', 'Reverie', 'Hush', 'Study', 'Interlude', 'Fan', 'Window', 'Margin', 'Hour'],
    moods: ['cozy', 'calm', 'relaxed', 'focused'],
    scenes: ['late-night', 'study', 'rain'],
    genres: ['lo-fi', 'instrumental'],
    energy: ['low'],
    voce: ['instrumental'],
    details: ['lofi', 'lo-fi', 'electric-piano', 'vinyl-crackle', 'light-rain', 'vinyl-noise', 'study-music', 'instrumental', 'cozy', 'late-night', 'warm', 'focus', 'rain', 'relaxed'],
    subjects: [
      'A cozy late-night study Lo-Fi track',
      'A warm late-night Lo-Fi instrumental',
      'A mellow Lo-Fi piece for late study',
      'A dusty late-night study groove',
      'A soft Lo-Fi instrumental for quiet hours',
      'A relaxed late-night Lo-Fi tune',
    ],
    verbs: [
      'wraps warm electric piano in soft vinyl crackle and light rain',
      'lets warm electric piano drift through vinyl crackle and gentle rain',
      'lays warm electric piano over vinyl hiss and a trace of rain',
      'mixes mellow electric piano with vinyl texture and light rain',
      'settles warm electric piano into crackling vinyl and faint rain',
    ],
    endings: [
      'for a calm, focused stretch of late-night study',
      'made for slow notes and quiet concentration',
      'keeping the desk lamp glow easy and unhurried',
      'with a soft pulse that helps the hours slip by',
      'leaving space to think and unwind',
    ],
  },
  {
    key: 'late_night_synthwave',
    core: 'Late night ambient synthwave, soft glowing neon and calm pulse',
    expectedDescriptor: 'dreamy vocal vocal',
    language: 'en',
    vocalStyle: 'dreamy vocal',
    titleAdj: ['Ambient', 'Neon', 'Midnight', 'Velvet', 'Starlit', 'Pale', 'Slow', 'Violet', 'Dreaming', 'Soft-Glow', 'Cobalt', 'Lunar', 'Glass', 'Electric', 'Quiet', 'Hazy', 'After-Hours', 'Moonlit', 'Silver', 'Fading', 'Distant', 'Low'],
    titleNoun: ['Pulse', 'Highway', 'Orbit', 'Glow', 'Horizon', 'Signal', 'Dream', 'Skyline', 'Echo', 'Beacon', 'Voyage', 'Mirage', 'Chrome', 'Tide', 'Night', 'Reverie', 'Drift', 'Lights', 'Cinema', 'Wave', 'Star', 'Boulevard', 'Haze', 'Current'],
    moods: ['dreamy', 'calm', 'nocturnal', 'serene'],
    scenes: ['late-night', 'neon', 'night-city'],
    genres: ['synthwave', 'ambient-synthwave', 'ambient'],
    energy: ['medium-low'],
    voce: ['dreamy-vocal'],
    details: ['synthwave', 'ambient', 'neon', 'pulse', 'atmospheric', 'dreamy-vocals', 'night-city', 'late-night', 'dreamy', 'calm'],
    subjects: [
      'A late-night ambient synthwave track',
      'A calm ambient synthwave melody',
      'A softly glowing synthwave nocturne',
      'A dreamy late-night synthwave tune',
      'A hypnotic ambient synthwave piece',
      'A slow-blooming synthwave reverie',
    ],
    verbs: [
      'drifts through soft glowing neon on a calm pulse',
      'rolls on a steady, calm pulse beneath soft neon light',
      'floats through gentle neon glows on a measured pulse',
      'cruises slowly under soft neon with a tranquil beat',
      'breathes in quiet neon light and a steady pulse',
    ],
    endings: [
      'with dreamy vocals fading into the midnight haze',
      'with dreamy vocals floating over the ambient drift',
      'with dreamy vocals wrapped in the soft neon glow',
      'with dreamy vocals extending the calm night',
      'with dreamy vocals rising gently through the pulse',
    ],
  },
  {
    key: 'violin_traumerei',
    core: '小提琴《梦幻曲》',
    expectedDescriptor: '',
    language: 'zxx',
    vocalStyle: 'instrumental',
    inst: true,
    titleAdj: ['Violin', 'Dreaming', 'Velvet', 'Gentle', 'Tender', 'Golden', 'Evening', 'Quiet', 'Soft', 'Silver', 'Lunar', 'Distant', 'Romantic', 'Hushed', 'Sweet', 'Classical', 'Warm', 'Poetic', 'Serene', 'Delicate', 'Lilting', 'Satin'],
    titleNoun: ['Reverie', 'Strings', 'Dream', 'Lullaby', 'Nocturne', 'Melody', 'Daydream', 'Bow', 'Echo', 'Song', 'Aria', 'Cadenza', 'Whisper', 'Serenade', 'Twilight', 'Prelude', 'Romance', 'Vignette', 'Rhapsody', 'Muse', 'Solace', 'Air', 'Waltz', 'Glow'],
    moods: ['tender', 'dreamy', 'romantic', 'serene'],
    scenes: ['recital', 'evening', 'concert-hall'],
    genres: ['classical', 'violin'],
    energy: ['gentle', 'low'],
    voce: ['instrumental'],
    details: ['violin', 'solo-violin', 'classical', 'reverie', 'instrumental', 'acoustic', 'lyrical', 'strings', 'tender', 'dreamy'],
    subjects: [
      'A tender solo violin rendition',
      'A delicate classical violin piece',
      'A gentle violin reading of a beloved reverie',
      'A lyrical solo violin performance',
    ],
    verbs: [
      'sings a dreamy classical melody with a soft bow',
      'traces a dreamlike melody in warm violin tones',
      'unfolds a romantic classical theme with delicate phrasing',
      'glides through a tender, dreamy theme',
    ],
    endings: [
      'with a quiet, recital-like intimacy',
      'lingering like a gentle daydream',
      'in a warm, unhurried chamber setting',
      'with a hush that suits the late evening',
    ],
  },
];
const FAMILY_BY_KEY = new Map(FAMILIES.map(function (f) { return [f.key, f]; }));
// The controlled detail vocabulary is the explicit union of all family detail labels.
for (const _family of FAMILIES) {
  for (const _detail of _family.details) DETAIL_VOCAB.add(_detail);
}

function log() {
  console.log.apply(console, arguments);
}

function sha256Hex(value) {
  return crypto.createHash('sha256').update(value).digest('hex');
}

function uuidV5(aceId) {
  const ns = Buffer.from(UUID_NAMESPACE.replace(/-/g, ''), 'hex');
  if (ns.length !== 16) throw new Error('UUID namespace must be 16 bytes');
  const hash = crypto.createHash('sha1').update(ns).update('ai-radio:round3:ace-music:' + aceId, 'utf8').digest();
  const bytes = Buffer.from(hash.subarray(0, 16));
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = bytes.toString('hex');
  return hex.slice(0, 8) + '-' + hex.slice(8, 12) + '-' + hex.slice(12, 16) + '-' + hex.slice(16, 20) + '-' + hex.slice(20, 32);
}

function writeJsonAtomic(filePath, value) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  const tmp = filePath + '.tmp.' + process.pid + '.' + Date.now();
  fs.writeFileSync(tmp, JSON.stringify(value, null, 2) + '\n', 'utf8');
  fs.renameSync(tmp, filePath);
}

function readJsonIfExists(filePath) {
  if (!fs.existsSync(filePath)) return null;
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function parseEnvFile(filePath) {
  const out = {};
  if (!fs.existsSync(filePath)) return out;
  const text = fs.readFileSync(filePath, 'utf8');
  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const eq = line.indexOf('=');
    if (eq <= 0) continue;
    const key = line.slice(0, eq).trim();
    let value = line.slice(eq + 1).trim();
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    if (!(key in out)) out[key] = value;
  }
  return out;
}

function dockerPassword(containerName) {
  try {
    const value = execFileSync('docker', ['exec', containerName, 'sh', '-c', 'printf %s "$POSTGRES_PASSWORD"'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    return value.length > 0 ? value : null;
  } catch (_err) {
    return null;
  }
}

function resolveDbConfig() {
  const direct = process.env.AI_RADIO_DATABASE_URL || process.env.DATABASE_URL;
  if (direct) return { connectionString: direct, ssl: false };
  const dotenv = parseEnvFile(path.join(PRODUCT_ROOT, 'service', '.env'));
  const host = process.env.POSTGRES_HOST || '127.0.0.1';
  // The dev compose stack publishes Postgres on host port 55433; the in-container
  // port remains 5432. Override with POSTGRES_PORT for another deployment.
  const port = Number(process.env.POSTGRES_PORT || 55433);
  const user = process.env.POSTGRES_USER || dotenv.POSTGRES_USER || 'postgres';
  const database = process.env.POSTGRES_DB || dotenv.POSTGRES_DB || 'ai_radio';
  let password = process.env.POSTGRES_PASSWORD;
  if (!password) {
    const runtime = dockerPassword('ai-radio-dev-postgres-1') || dockerPassword('ai-radio-dev-postgres-1');
    password = runtime || dotenv.POSTGRES_PASSWORD || '';
  }
  return { host: host, port: port, user: user, database: database, password: password };
}

async function withDb(fn) {
  const cfg = resolveDbConfig();
  const client = new Client(cfg);
  await client.connect();
  try {
    return await fn(client);
  } finally {
    await client.end();
  }
}

function parseAceRemainder(rawCaption, family) {
  const remainder = rawCaption.slice(family.core.length);
  const m = /^(?:（([^）]*)）)?(?:,\s*(.*))?$/.exec(remainder);
  if (!m) return null;
  const arrangementRawFull = (m[1] || '').trim();
  const descriptor = (m[2] || '').trim();
  if (descriptor !== family.expectedDescriptor) return null;
  const arrangementRaw = arrangementRawFull.replace(/\s*#\d{1,2}:\d{2}\s*$/, '').trim();
  let arrangement = null;
  if (arrangementRaw.length > 0) {
    arrangement = ARRANGEMENTS[arrangementRaw];
    if (!arrangement) return null;
  }
  return {
    arrangement: arrangement,
    arrangementRaw: arrangementRaw || null,
    arrangementRawFull: arrangementRawFull || null,
    descriptorRaw: descriptor || null,
  };
}

function classifyCaption(rawCaption) {
  for (const family of FAMILIES) {
    if (rawCaption.startsWith(family.core)) {
      const parsed = parseAceRemainder(rawCaption, family);
      if (parsed) return { family: family, parsed: parsed };
    }
  }
  return null;
}

function sampleAudioHealth(audioPath, sizeBytes) {
  if (sizeBytes <= 0 || sizeBytes % SOURCE_BYTES_PER_FRAME !== 0) {
    return { ok: false, reason: 'audio.f32 byte length is not a whole number of 48 kHz stereo frames' };
  }
  const chunkBytes = SOURCE_SAMPLE_RATE * SOURCE_BYTES_PER_FRAME; // one second
  const buffer = Buffer.alloc(chunkBytes);
  const fd = fs.openSync(audioPath, 'r');
  const rmsValues = [];
  let peakOverall = 0;
  try {
    for (const frac of [0.2, 0.5, 0.8]) {
      const frame = Math.floor((sizeBytes / SOURCE_BYTES_PER_FRAME) * frac);
      const offset = frame * SOURCE_BYTES_PER_FRAME;
      const bytesRead = fs.readSync(fd, buffer, 0, chunkBytes, offset);
      if (bytesRead < 4096) return { ok: false, reason: 'short read from audio.f32' };
      const floats = new Float32Array(buffer.buffer, buffer.byteOffset, Math.floor(bytesRead / 4));
      let sumSq = 0;
      let peak = 0;
      for (let i = 0; i < floats.length; i += 1) {
        const v = floats[i];
        if (!Number.isFinite(v)) return { ok: false, reason: 'non-finite sample in audio.f32' };
        sumSq += v * v;
        const a = Math.abs(v);
        if (a > peak) peak = a;
      }
      const rms = Math.sqrt(sumSq / floats.length);
      rmsValues.push(Number(rms.toFixed(4)));
      if (peak > peakOverall) peakOverall = peak;
    }
  } finally {
    fs.closeSync(fd);
  }
  const maxRms = Math.max.apply(null, rmsValues);
  if (maxRms < 0.002 || peakOverall < 0.01) {
    return { ok: false, reason: 'sampled audio is silent (rms=' + rmsValues.join(',') + ' peak=' + peakOverall + ')' };
  }
  return { ok: true, rms: rmsValues, peak: Number(peakOverall.toFixed(3)) };
}

function scanAce(aceDir, options) {
  const opts = options || {};
  const minSeconds = opts.minSeconds === undefined ? MIN_SOURCE_SECONDS : opts.minSeconds;
  if (!fs.existsSync(aceDir) || !fs.statSync(aceDir).isDirectory()) {
    throw new Error('ACE outputs directory not found: ' + aceDir);
  }
  const entries = fs.readdirSync(aceDir, { withFileTypes: true }).filter(function (e) { return e.isDirectory(); });
  const candidates = [];
  const skipped = { noSession: 0, badSession: 0, notComplete: 0, noAudio: 0, short: 0, invalidRaw: 0, unrecognizedCaption: 0, unhealthy: 0 };
  for (const entry of entries) {
    const aceId = entry.name;
    if (!/^[0-9a-f]{32}$/.test(aceId)) { continue; }
    const dir = path.join(aceDir, aceId);
    const sessionPath = path.join(dir, 'session.json');
    const audioPath = path.join(dir, 'audio.f32');
    if (!fs.existsSync(sessionPath)) { skipped.noSession += 1; continue; }
    if (!fs.existsSync(audioPath)) { skipped.noAudio += 1; continue; }
    let session;
    try {
      session = JSON.parse(fs.readFileSync(sessionPath, 'utf8'));
    } catch (_err) {
      skipped.badSession += 1;
      continue;
    }
    if (session.status !== 'complete') { skipped.notComplete += 1; continue; }
    const sizeBytes = fs.statSync(audioPath).size;
    const durationSec = Math.round((sizeBytes / SOURCE_BYTES_PER_SECOND) * 100) / 100;
    if (durationSec < minSeconds) { skipped.short += 1; continue; }
    const optsObj = session.options || {};
    const inputObj = session.input || {};
    const rawCaption = String(optsObj.caption || inputObj.caption || '').trim();
    const classified = classifyCaption(rawCaption);
    if (!classified) { skipped.unrecognizedCaption += 1; continue; }
    const health = sampleAudioHealth(audioPath, sizeBytes);
    if (!health.ok) { skipped.unhealthy += 1; continue; }
    const stat = fs.statSync(audioPath);
    candidates.push({
      aceId: aceId,
      familyKey: classified.family.key,
      rawCaption: rawCaption,
      arrangementKey: classified.parsed.arrangement ? classified.parsed.arrangement.key : null,
      arrangementRaw: classified.parsed.arrangementRaw,
      descriptorRaw: classified.parsed.descriptorRaw,
      reportedLanguage: optsObj.language === undefined ? (inputObj.language === undefined ? null : String(inputObj.language)) : String(optsObj.language),
      seed: typeof optsObj.seed === 'number' ? optsObj.seed : (typeof session.seed === 'number' ? session.seed : null),
      order: typeof session.order === 'number' ? session.order : null,
      groupKey: typeof session.group_key === 'string' ? session.group_key : null,
      plannedDurationSec: optsObj.duration === undefined ? null : Number(optsObj.duration),
      sourceBytes: sizeBytes,
      durationSec: durationSec,
      mtimeMs: stat.mtimeMs,
      health: health,
    });
  }
  candidates.sort(function (a, b) { return a.aceId < b.aceId ? -1 : a.aceId > b.aceId ? 1 : 0; });
  return { candidates: candidates, skipped: skipped, totalDirs: entries.length };
}

function mulberry32FromHex(hex) {
  let state = parseInt(hex.slice(0, 8), 16) >>> 0;
  return function () {
    state = (state + 0x6D2B79F5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const titlePoolCache = new Map();
function buildTitlePool(family) {
  if (titlePoolCache.has(family.key)) return titlePoolCache.get(family.key);
  const raw = [];
  const seen = new Set();
  function stemWord(w) {
    return String(w).toLowerCase().replace(/[^a-z]/g, '').replace(/(ing|ed|y|e|s)$/, '').slice(0, 4);
  }
  for (const adj of family.titleAdj) {
    for (const noun of family.titleNoun) {
      const title = adj + ' ' + noun;
      if (adj.toLowerCase() === noun.toLowerCase()) continue;
      const nounStem = stemWord(noun);
      const adjStems = adj.toLowerCase().split(/[^a-z]+/).filter(function (x) { return x.length >= 3; }).map(stemWord);
      if (adjStems.includes(nounStem) || stemWord(noun).startsWith(stemWord(adj)) || stemWord(adj).startsWith(stemWord(noun)) || adj.toLowerCase().endsWith(noun.toLowerCase())) continue;
      if (title.length > 100) continue;
      const lower = title.toLowerCase();
      if (seen.has(lower)) continue;
      seen.add(lower);
      raw.push(title);
    }
  }
  if (raw.length < 60) throw new Error('Title pool too small for ' + family.key + ': ' + raw.length);
  const rnd = mulberry32FromHex(sha256Hex('ai-radio:round3:title-pool:v1:' + family.key));
  const shuffled = raw.slice();
  for (let i = shuffled.length - 1; i > 0; i -= 1) {
    const j = Math.floor(rnd() * (i + 1));
    const tmp = shuffled[i];
    shuffled[i] = shuffled[j];
    shuffled[j] = tmp;
  }
  titlePoolCache.set(family.key, shuffled);
  return shuffled;
}

function assertFacetAllowed(facet, value) {
  const allowed = FACET_VOCAB[facet];
  if (!allowed || !allowed.includes(value)) throw new Error('Controlled vocabulary violation: ' + facet + ':' + value);
}

function buildTags(family, arrangement) {
  const tags = new Set();
  for (const value of family.moods) { assertFacetAllowed('mood', value); tags.add('mood:' + value); }
  for (const value of family.scenes) { assertFacetAllowed('scene', value); tags.add('scene:' + value); }
  for (const value of family.genres) { assertFacetAllowed('genre', value); tags.add('genre:' + value); }
  for (const value of family.energy) { assertFacetAllowed('energy', value); tags.add('energy:' + value); }
  for (const value of family.voce) { assertFacetAllowed('voice', value); tags.add('voice:' + value); }
  assertFacetAllowed('language', family.language);
  tags.add('language:' + family.language);
  if (arrangement) {
    assertFacetAllowed('arrangement', arrangement.tag.split(':')[1]);
    tags.add(arrangement.tag);
  }
  for (const value of family.details) {
    if (!DETAIL_VOCAB.has(value)) throw new Error('Detail vocabulary violation: ' + value + ' (family ' + family.key + ')');
    tags.add(value);
  }
  return Array.from(tags).sort();
}

function allocateMetadata(family, candidate, reserved) {
  const pool = buildTitlePool(family);
  let title = null;
  for (const option of pool) {
    const lower = option.toLowerCase();
    if (!reserved.titles.has(lower)) { title = option; break; }
  }
  if (!title) throw new Error('Title pool exhausted for ' + family.key);
  reserved.titles.add(title.toLowerCase());
  const arrangement = candidate.arrangementKey ? ARRANGEMENTS[candidate.arrangementRaw] : null;
  if (candidate.arrangementKey && !arrangement) throw new Error('Unknown arrangement ' + candidate.arrangementRaw);
  const arrClause = arrangement ? arrangement.clause : '';
  let caption = null;
  for (let nonce = 0; nonce < 5000; nonce += 1) {
    const digest = crypto.createHash('sha256').update(family.key + '|' + candidate.aceId + '|caption|' + nonce).digest();
    const subject = family.subjects[digest.readUInt32BE(0) % family.subjects.length];
    const verb = family.verbs[digest.readUInt32BE(4) % family.verbs.length];
    const ending = family.endings[digest.readUInt32BE(8) % family.endings.length];
    const option = subject + ' ' + verb + arrClause + ', ' + ending + '.';
    const lower = option.toLowerCase();
    if (!reserved.captions.has(lower)) { caption = option; break; }
  }
  if (!caption) throw new Error('Caption pool exhausted for ' + family.key);
  reserved.captions.add(caption.toLowerCase());
  return {
    title: title,
    caption: caption,
    tags: buildTags(family, arrangement),
    language: family.language,
    vocal_style: family.vocalStyle,
  };
}

function makeTrackRecord(family, candidate, metadata) {
  const aceId = candidate.aceId;
  return {
    ace_id: aceId,
    uuid: uuidV5(aceId),
    family: family.key,
    title: metadata.title,
    caption: metadata.caption,
    language: metadata.language,
    vocal_style: metadata.vocal_style,
    tags: metadata.tags,
    duration_sec: candidate.durationSec,
    source: {
      file: 'audio.f32',
      format: 'f32le',
      sample_rate_hz: SOURCE_SAMPLE_RATE,
      channels: SOURCE_CHANNELS,
      bytes: candidate.sourceBytes,
      duration_sec: candidate.durationSec,
      health: candidate.health,
    },
    ace: {
      status: 'complete',
      order: candidate.order,
      seed: candidate.seed,
      group_key: candidate.groupKey,
      reported_language: candidate.reportedLanguage,
      planned_duration_sec: candidate.plannedDurationSec,
      raw_caption: candidate.rawCaption,
      arrangement_raw: candidate.arrangementRawFull,
      arrangement_key: candidate.arrangementKey,
      descriptor_raw: candidate.descriptorRaw,
    },
    audio: null,
  };
}

function reservedFromTracks(tracks) {
  const reserved = { titles: new Set(), captions: new Set() };
  for (const t of tracks) {
    reserved.titles.add(String(t.title).toLowerCase());
    reserved.captions.add(String(t.caption).toLowerCase());
  }
  return reserved;
}

async function loadExistingMetadata() {
  return withDb(async function (client) {
    const res = await client.query('SELECT title, caption FROM tracks');
    const reserved = { titles: new Set(), captions: new Set() };
    for (const row of res.rows) {
      if (row.title) reserved.titles.add(String(row.title).toLowerCase());
      if (row.caption) reserved.captions.add(String(row.caption).toLowerCase());
    }
    return reserved;
  });
}

function manifestSummary(manifest) {
  const counts = {};
  for (const t of manifest.tracks) counts[t.family] = (counts[t.family] || 0) + 1;
  return {
    catalog_version: manifest.catalog_version,
    selected: manifest.tracks.length,
    staged: manifest.tracks.filter(function (t) { return t.audio && t.audio.opus && t.audio.m4a; }).length,
    families: counts,
  };
}

async function cmdPlan(opts) {
  const manifestPath = opts.manifest;
  const existing = readJsonIfExists(manifestPath);
  if (existing && !opts.force) {
    log('Manifest already exists; keeping its stable selection and UUID mapping: ' + manifestPath);
    log(JSON.stringify(manifestSummary(existing), null, 2));
    return;
  }
  if (existing && opts.force) throw new Error('Refusing to overwrite an existing manifest (stable UUID mapping). Move it explicitly if you really mean to reselect.');
  const scan = scanAce(opts.aceDir, {});
  const reserved = await loadExistingMetadata();
  const byFamily = new Map(FAMILIES.map(function (f) { return [f.key, []]; }));
  for (const cand of scan.candidates) byFamily.get(cand.familyKey).push(cand);
  const selected = [];
  const counts = {};
  for (const family of FAMILIES) {
    const quota = INITIAL_QUOTAS[family.key];
    const pool = byFamily.get(family.key);
    if (pool.length < quota) throw new Error('Not enough eligible tracks for ' + family.key + ': have ' + pool.length + ', need ' + quota);
    const chosen = pool.slice(0, quota);
    counts[family.key] = chosen.length;
    for (const cand of chosen) {
      const metadata = allocateMetadata(family, cand, reserved);
      selected.push(makeTrackRecord(family, cand, metadata));
    }
  }
  if (selected.length !== 500) throw new Error('Expected 500 selected tracks, got ' + selected.length);
  const uuidSet = new Set(selected.map(function (t) { return t.uuid; }));
  if (uuidSet.size !== selected.length) throw new Error('UUID collision in selected tracks');
  const manifest = {
    schema_version: 1,
    catalog_version: CATALOG_VERSION,
    uuid_namespace: UUID_NAMESPACE,
    uuid_name_format: 'UUIDv5(namespace, "ai-radio:round3:ace-music:" + aceId)',
    selected_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
    ace_versions_dir: opts.aceDir,
    selection: {
      policy: 'completed ACE audio.f32 >= 150s, healthy non-silent sample, recognized music caption families, proportional family quotas; each family sorted by ACE id ascending',
      quotas: INITIAL_QUOTAS,
      selected: selected.length,
    },
    controlled_vocabulary: FACET_VOCAB,
    scan_stats: {
      total_version_dirs: scan.totalDirs,
      eligible_candidates: scan.candidates.length,
      skipped: scan.skipped,
      eligible_by_family: Object.fromEntries(Array.from(byFamily.entries()).map(function (e) { return [e[0], e[1].length]; })),
    },
    tracks: selected,
  };
  writeJsonAtomic(manifestPath, manifest);
  log('Planned ' + selected.length + ' tracks -> ' + manifestPath);
  log(JSON.stringify(manifestSummary(manifest), null, 2));
}

let tmpCounter = 0;
function runProcess(bin, args, timeoutMs) {
  return new Promise(function (resolve) {
    const child = spawn(bin, args, { stdio: ['ignore', 'pipe', 'pipe'] });
    let stdout = '';
    let stderr = '';
    let settled = false;
    const timer = setTimeout(function () {
      if (!settled) {
        settled = true;
        try { child.kill('SIGKILL'); } catch (_err) { /* ignore */ }
        resolve({ code: -1, stdout: stdout, stderr: stderr + '\nTIMEOUT after ' + timeoutMs + 'ms' });
      }
    }, timeoutMs || 300000);
    child.stdout.on('data', function (d) { if (stdout.length < 200000) stdout += d.toString(); });
    child.stderr.on('data', function (d) { if (stderr.length < 60000) stderr += d.toString(); });
    child.on('error', function (err) {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve({ code: -1, stdout: stdout, stderr: String(err && err.message ? err.message : err) });
    });
    child.on('close', function (code) {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve({ code: code === null ? -1 : code, stdout: stdout, stderr: stderr });
    });
  });
}

async function probeAudio(filePath) {
  const res = await runProcess('ffprobe', ['-v', 'error', '-show_entries', 'format=duration,size,bit_rate,format_name:stream=codec_name,sample_rate,channels,bit_rate', '-of', 'json', filePath], 30000);
  if (res.code !== 0) throw new Error('ffprobe failed for ' + filePath + ': ' + res.stderr.trim().slice(0, 300));
  const parsed = JSON.parse(res.stdout);
  const streams = Array.isArray(parsed.streams) ? parsed.streams : [];
  const audioStream = streams.find(function (s) { return s.codec_name != null; });
  if (!audioStream) throw new Error('No audio stream in ' + filePath);
  const duration = Number(parsed.format && parsed.format.duration);
  const size = Number(parsed.format && parsed.format.size);
  if (!Number.isFinite(duration) || duration <= 0) throw new Error('Invalid duration in ' + filePath);
  return {
    codec_name: audioStream.codec_name,
    sample_rate: Number(audioStream.sample_rate),
    channels: Number(audioStream.channels),
    bit_rate: audioStream.bit_rate ? Number(audioStream.bit_rate) : (parsed.format && parsed.format.bit_rate ? Number(parsed.format.bit_rate) : null),
    duration_sec: Math.round(duration * 100) / 100,
    size_bytes: Number.isFinite(size) ? size : fs.statSync(filePath).size,
    format_name: parsed.format && parsed.format.format_name ? String(parsed.format.format_name) : null,
  };
}

function validateProbe(probe, expectedCodec, sourceDurationSec, label) {
  const codecs = expectedCodec === 'aac' ? ['aac'] : ['opus'];
  if (!codecs.includes(probe.codec_name)) throw new Error(label + ': unexpected codec ' + probe.codec_name);
  if (probe.sample_rate !== SOURCE_SAMPLE_RATE) throw new Error(label + ': unexpected sample rate ' + probe.sample_rate);
  if (probe.channels !== SOURCE_CHANNELS) throw new Error(label + ': unexpected channel count ' + probe.channels);
  if (Math.abs(probe.duration_sec - sourceDurationSec) > 1.5) throw new Error(label + ': duration ' + probe.duration_sec + ' differs from source ' + sourceDurationSec);
  if (!(probe.size_bytes > 10000)) throw new Error(label + ': suspiciously small file ' + probe.size_bytes);
}

function audioFromProbes(track, stationId, m4aProbe, opusProbe) {
  const uuid = track.uuid;
  return {
    source: {
      file: 'audio.f32', format: 'f32le', sample_rate_hz: SOURCE_SAMPLE_RATE, channels: SOURCE_CHANNELS,
      bytes: track.source.bytes, duration_sec: track.duration_sec,
    },
    m4a: {
      path: 'cdn/tracks/' + uuid + '.m4a', codec: 'aac', sample_rate_hz: SOURCE_SAMPLE_RATE, channels: SOURCE_CHANNELS,
      bitrate_kbps: 128, duration_sec: m4aProbe.duration_sec, size_bytes: fs.statSync(path.join(CDN_DIR, uuid + '.m4a')).size,
      format_name: m4aProbe.format_name,
    },
    opus: {
      path: 'audio/tracks/' + stationId + '/' + uuid + '.opus', storage_key: 'tracks/' + stationId + '/' + uuid + '.opus',
      codec: 'opus', sample_rate_hz: SOURCE_SAMPLE_RATE, channels: SOURCE_CHANNELS, bitrate_kbps: 128,
      duration_sec: opusProbe.duration_sec, size_bytes: fs.statSync(path.join(AUDIO_DIR, stationId, uuid + '.opus')).size,
      format_name: opusProbe.format_name,
    },
    encoder: 'ffmpeg single-pass: aac 128k (+faststart) + libopus 128k, 48 kHz stereo, metadata stripped',
  };
}

async function ensureTranscoded(track, ctx) {
  const uuid = track.uuid;
  const cdnPath = path.join(CDN_DIR, uuid + '.m4a');
  const opusPath = path.join(AUDIO_DIR, ctx.stationId, uuid + '.opus');
  if (track.audio && track.audio.opus && track.audio.m4a && fs.existsSync(cdnPath) && fs.existsSync(opusPath)) {
    const sM = fs.statSync(cdnPath).size;
    const sO = fs.statSync(opusPath).size;
    if (sM === track.audio.m4a.size_bytes && sO === track.audio.opus.size_bytes && sM > 10000 && sO > 10000) {
      return { status: 'skipped' };
    }
  }
  if (fs.existsSync(cdnPath) && fs.existsSync(opusPath) && fs.statSync(cdnPath).size > 10000 && fs.statSync(opusPath).size > 10000) {
    try {
      const m4aProbe = await probeAudio(cdnPath);
      const opusProbe = await probeAudio(opusPath);
      validateProbe(m4aProbe, 'aac', track.duration_sec, uuid + '.m4a');
      validateProbe(opusProbe, 'opus', track.duration_sec, uuid + '.opus');
      track.audio = audioFromProbes(track, ctx.stationId, m4aProbe, opusProbe);
      return { status: 'verified-existing' };
    } catch (err) {
      log('Re-encoding ' + uuid + ' because existing output failed validation: ' + err.message);
    }
  }
  const srcPath = path.join(ctx.aceDir, track.ace_id, 'audio.f32');
  if (!fs.existsSync(srcPath)) throw new Error('Source audio missing: ' + srcPath);
  fs.mkdirSync(CDN_DIR, { recursive: true });
  fs.mkdirSync(path.dirname(opusPath), { recursive: true });
  const suffix = '.' + process.pid + '.' + (tmpCounter += 1) + '.tmp';
  const tmpM4a = path.join(CDN_DIR, '.' + uuid + suffix + '.m4a');
  const tmpOpus = path.join(path.dirname(opusPath), '.' + uuid + suffix + '.opus');
  try {
    const args = [
      '-hide_banner', '-loglevel', 'error', '-y',
      '-f', 'f32le', '-ar', String(SOURCE_SAMPLE_RATE), '-ac', String(SOURCE_CHANNELS), '-i', srcPath,
      '-map', '0:a', '-vn', '-map_metadata', '-1', '-c:a', 'aac', '-b:a', '128k', '-movflags', '+faststart', tmpM4a,
      '-map', '0:a', '-vn', '-map_metadata', '-1', '-c:a', 'libopus', '-b:a', '128k', '-application', 'audio', tmpOpus,
    ];
    const res = await runProcess('ffmpeg', args, 300000);
    if (res.code !== 0) throw new Error('ffmpeg failed: ' + res.stderr.trim().slice(0, 500));
    const m4aProbe = await probeAudio(tmpM4a);
    const opusProbe = await probeAudio(tmpOpus);
    validateProbe(m4aProbe, 'aac', track.duration_sec, uuid + '.m4a');
    validateProbe(opusProbe, 'opus', track.duration_sec, uuid + '.opus');
    fs.renameSync(tmpM4a, cdnPath);
    fs.renameSync(tmpOpus, opusPath);
    track.audio = audioFromProbes(track, ctx.stationId, m4aProbe, opusProbe);
    return { status: 'transcoded' };
  } catch (err) {
    try { if (fs.existsSync(tmpM4a)) fs.unlinkSync(tmpM4a); } catch (_e) { /* ignore */ }
    try { if (fs.existsSync(tmpOpus)) fs.unlinkSync(tmpOpus); } catch (_e) { /* ignore */ }
    throw err;
  }
}

async function resolveStationId() {
  try {
    return await withDb(async function (client) {
      const res = await client.query('SELECT id FROM stations WHERE slug = $1', [DEFAULT_STATION_SLUG]);
      if (res.rows.length === 1) return res.rows[0].id;
      return STATION_ID_FALLBACK;
    });
  } catch (_err) {
    return STATION_ID_FALLBACK;
  }
}

async function stageTracks(manifest, manifestPath, tracks, opts) {
  const stationId = await resolveStationId();
  const jobs = Math.max(1, opts.jobs || 6);
  const ctx = { stationId: stationId, aceDir: opts.aceDir };
  let nextIndex = 0;
  let done = 0;
  let transcoded = 0;
  let skipped = 0;
  const failures = [];
  const started = Date.now();
  async function worker() {
    while (true) {
      const myIndex = nextIndex;
      nextIndex += 1;
      if (myIndex >= tracks.length) return;
      const track = tracks[myIndex];
      try {
        const result = await ensureTranscoded(track, ctx);
        if (result.status === 'transcoded') transcoded += 1;
        else skipped += 1;
      } catch (err) {
        failures.push({ ace_id: track.ace_id, uuid: track.uuid, error: err.message });
        log('FAILED ' + track.uuid + ' (' + track.ace_id + '): ' + err.message);
      }
      done += 1;
      if (done % 5 === 0 || done === tracks.length) {
        if (opts.shouldSave !== false) {
          manifest.updated_at = new Date().toISOString();
          writeJsonAtomic(manifestPath, manifest);
        }
        log('stage progress ' + done + '/' + tracks.length + ' (transcoded=' + transcoded + ', skipped=' + skipped + ', failed=' + failures.length + ', elapsed=' + Math.round((Date.now() - started) / 1000) + 's)');
      }
    }
  }
  const workers = [];
  for (let i = 0; i < Math.min(jobs, tracks.length); i += 1) workers.push(worker());
  await Promise.all(workers);
  if (opts.shouldSave !== false) {
    manifest.updated_at = new Date().toISOString();
    writeJsonAtomic(manifestPath, manifest);
  }
  return { transcoded: transcoded, skipped: skipped, failed: failures, stationId: stationId };
}

async function cmdStage(opts) {
  const manifest = readJsonIfExists(opts.manifest);
  if (!manifest) throw new Error('Manifest not found: ' + opts.manifest + ' (run plan first)');
  const result = await stageTracks(manifest, opts.manifest, manifest.tracks, opts);
  log('Stage complete: transcoded=' + result.transcoded + ' skipped=' + result.skipped + ' failed=' + result.failed.length);
  if (result.failed.length > 0) {
    for (const f of result.failed) log('  failed ' + f.uuid + ' ' + f.ace_id + ': ' + f.error);
    process.exitCode = 1;
  }
}

function readServiceRuntimeNumber(name, fallback) {
  if (process.env[name] !== undefined && process.env[name] !== '') {
    const v = Number(process.env[name]);
    if (Number.isFinite(v) && v > 0) return v;
  }
  try {
    const value = execFileSync('docker', ['exec', 'ai-radio-dev-service-1', 'sh', '-c', 'printf %s "$' + name + '"'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim();
    if (value !== '') {
      const v = Number(value);
      if (Number.isFinite(v) && v > 0) return v;
    }
  } catch (_err) { /* optional local container lookup */ }
  return fallback;
}

function buildGenerationParams(track) {
  const ace = track.ace;
  return {
    source: 'ace-music-local',
    provider: 'ace-music',
    backend: 'local-ace-music-outputs',
    catalog_version: CATALOG_VERSION,
    ace_id: track.ace_id,
    ace_version_id: track.ace_id,
    ace_status: ace.status,
    ace_order: ace.order,
    ace_seed: ace.seed,
    ace_group_key: ace.group_key,
    ace_reported_language: ace.reported_language,
    ace_planned_duration_sec: ace.planned_duration_sec,
    ace_original_caption: ace.raw_caption,
    ace_original_arrangement: ace.arrangement_raw,
    ace_original_vocal_descriptor: ace.descriptor_raw,
    arrangement_key: ace.arrangement_key,
    source_audio: {
      file: 'audio.f32', format: 'f32le', sample_rate_hz: SOURCE_SAMPLE_RATE, channels: SOURCE_CHANNELS,
      size_bytes: track.source.bytes, duration_sec: track.duration_sec,
    },
    transcode: {
      m4a: { codec: 'aac', bitrate_kbps: 128, size_bytes: track.audio.m4a.size_bytes, duration_sec: track.audio.m4a.duration_sec },
      opus: { codec: 'opus', bitrate_kbps: 128, size_bytes: track.audio.opus.size_bytes, duration_sec: track.audio.opus.duration_sec },
    },
    public_metadata: {
      title_source: 'catalog-english-translation',
      caption_source: 'generated-plan-english-translation',
      language_basis: track.language === 'zxx' ? 'instrumental plan (no vocal descriptor)' : 'caption script plus vocal descriptor',
      original_caption_language: track.family === 'afternoon_neosoul' || track.family === 'sunset_dream_pop' || track.family === 'late_night_synthwave' ? 'en' : (track.language === 'zxx' ? 'zh' : 'zh'),
    },
    // Compatibility keys used by earlier worker rows / local admin views.
    prompt: ace.raw_caption,
    language: track.language,
    vocal_style: track.vocal_style,
    target_duration_sec: Math.round(track.duration_sec),
  };
}

async function applyTracksToDb(manifest, opts) {
  const tracks = manifest.tracks;
  for (const track of tracks) {
    if (!track.audio || !track.audio.m4a || !track.audio.opus) {
      throw new Error('Track not staged: ' + track.uuid + ' (' + track.ace_id + '). Run stage first.');
    }
    const cdnPath = path.join(CDN_DIR, track.uuid + '.m4a');
    const opusPath = path.join(AUDIO_DIR, opts.stationId || STATION_ID_FALLBACK, track.uuid + '.opus');
    if (!fs.existsSync(cdnPath) || !fs.existsSync(opusPath)) throw new Error('Staged audio missing for ' + track.uuid);
    if (fs.statSync(cdnPath).size !== track.audio.m4a.size_bytes || fs.statSync(opusPath).size !== track.audio.opus.size_bytes) {
      throw new Error('Staged audio size mismatch for ' + track.uuid);
    }
  }
  return withDb(async function (client) {
    await client.query('BEGIN');
    try {
      await client.query("SELECT pg_advisory_xact_lock(hashtext('ai-radio-round3-catalog-import'))");
      await client.query('LOCK TABLE tracks IN SHARE ROW EXCLUSIVE MODE');
      const stationRes = await client.query('SELECT id, slug, max_tracks, max_storage_bytes FROM stations WHERE slug = $1', [DEFAULT_STATION_SLUG]);
      if (stationRes.rows.length !== 1) throw new Error('Expected one station with slug ' + DEFAULT_STATION_SLUG + ', got ' + stationRes.rows.length);
      const station = stationRes.rows[0];
      const usageRes = await client.query("SELECT count(*)::int AS available_count, COALESCE(sum(audio_size_bytes), 0)::bigint AS available_bytes FROM tracks WHERE station_id = $1 AND audio_status = 'available'", [station.id]);
      const availableCount = Number(usageRes.rows[0].available_count);
      const availableBytes = Number(usageRes.rows[0].available_bytes);
      const ids = tracks.map(function (t) { return t.uuid; });
      const existingRes = await client.query('SELECT id, track_no, title, generation_params_json, audio_status FROM tracks WHERE id = ANY($1::uuid[])', [ids]);
      const existing = new Map(existingRes.rows.map(function (r) { return [r.id, r]; }));
      for (const [id, row] of existing.entries()) {
        const gp = row.generation_params_json || {};
        const track = tracks.find(function (t) { return t.uuid === id; });
        if (gp.source !== 'ace-music-local' || gp.ace_id !== track.ace_id) {
          throw new Error('UUID collision with a non-catalog track: ' + id + ' (existing title: ' + row.title + ')');
        }
      }
      const newTracks = tracks.filter(function (t) { return !existing.has(t.uuid); });
      const newOpusBytes = newTracks.reduce(function (sum, t) { return sum + t.audio.opus.size_bytes; }, 0);
      const stationMaxTracks = Number(station.max_tracks);
      const stationMaxBytes = Number(station.max_storage_bytes);
      const globalMaxTracks = readServiceRuntimeNumber('GLOBAL_MAX_TRACKS', stationMaxTracks);
      const globalMaxBytes = readServiceRuntimeNumber('GLOBAL_MAX_STORAGE_BYTES', stationMaxBytes);
      const effectiveMaxTracks = Math.min(stationMaxTracks, globalMaxTracks);
      const effectiveMaxBytes = Math.min(stationMaxBytes, globalMaxBytes);
      if (availableCount + newTracks.length > effectiveMaxTracks) {
        throw new Error('Capacity gate: available=' + availableCount + ' + new=' + newTracks.length + ' exceeds effective max tracks ' + effectiveMaxTracks + ' (station ' + stationMaxTracks + ', global ' + globalMaxTracks + '). Ask lead/service owner to raise capacity first.');
      }
      if (availableBytes + newOpusBytes > effectiveMaxBytes) {
        throw new Error('Capacity gate: available bytes=' + availableBytes + ' + new=' + newOpusBytes + ' exceeds effective max storage ' + effectiveMaxBytes + '.');
      }
      const maxRes = await client.query('SELECT COALESCE(max(track_no), 0)::int AS max_no FROM tracks');
      let nextTrackNo = Number(maxRes.rows[0].max_no) + 1;
      const baseTime = Date.now();
      let newIndex = 0;
      let insertedCount = 0;
      let updatedCount = 0;
      const insertedNos = [];
      for (const track of tracks) {
        const opusSize = Number(track.audio.opus.size_bytes);
        const genParams = buildGenerationParams(track);
        const specHash = sha256Hex('ai-radio:round3:ace-local:v1:' + track.ace_id);
        const storageKey = 'tracks/' + station.id + '/' + track.uuid + '.opus';
        const existingRow = existing.get(track.uuid);
        if (existingRow) {
          await client.query(
            'UPDATE tracks SET station_id = $2, spec_hash = $3, title = $4, caption = $5, lyrics = NULL, vocal_style = $6, language = $7, tags = $8, duration_sec = $9, bpm = NULL, musical_key = NULL, seed = $10, generation_params_json = $11::jsonb, storage_driver = $12, storage_key = $13, audio_codec = $14, audio_size_bytes = $15, audio_status = $16, evicted_at = NULL, updated_at = now() WHERE id = $1',
            [track.uuid, station.id, specHash, track.title, track.caption, track.vocal_style, track.language, track.tags, track.duration_sec, track.ace.seed, JSON.stringify(genParams), 'local', storageKey, 'opus', opusSize, 'available'],
          );
          updatedCount += 1;
        } else {
          const createdAt = new Date(baseTime + newIndex).toISOString();
          newIndex += 1;
          const trackNo = nextTrackNo;
          nextTrackNo += 1;
          await client.query(
            'INSERT INTO tracks (id, track_no, station_id, spec_hash, title, caption, lyrics, vocal_style, language, tags, duration_sec, bpm, musical_key, seed, generation_params_json, storage_driver, storage_key, audio_codec, audio_size_bytes, audio_status, is_pinned, play_count, last_played_at, evicted_at, created_at, updated_at) VALUES ($1,$2,$3,$4,$5,$6,NULL,$7,$8,$9,$10,NULL,NULL,$11,$12::jsonb,$13,$14,$15,$16,$17,$18,$19,NULL,NULL,$20,$21)',
            [track.uuid, trackNo, station.id, specHash, track.title, track.caption, track.vocal_style, track.language, track.tags, track.duration_sec, track.ace.seed, JSON.stringify(genParams), 'local', storageKey, 'opus', opusSize, 'available', false, 0, createdAt, createdAt],
          );
          insertedCount += 1;
          insertedNos.push(trackNo);
        }
      }
      await client.query('COMMIT');
      return {
        station_id: station.id, station_max_tracks: stationMaxTracks, station_max_bytes: stationMaxBytes,
        global_max_tracks: globalMaxTracks, global_max_bytes: globalMaxBytes,
        available_before: availableCount, available_bytes_before: availableBytes,
        inserted: insertedCount, updated: updatedCount,
        new_track_no_first: insertedNos.length ? insertedNos[0] : null,
        new_track_no_last: insertedNos.length ? insertedNos[insertedNos.length - 1] : null,
        inserted_opus_bytes: newOpusBytes,
      };
    } catch (err) {
      try { await client.query('ROLLBACK'); } catch (_e) { /* ignore */ }
      throw err;
    }
  });
}

async function cmdApply(opts) {
  const manifest = readJsonIfExists(opts.manifest);
  if (!manifest) throw new Error('Manifest not found: ' + opts.manifest);
  const stationId = await resolveStationId();
  const result = await applyTracksToDb(manifest, { stationId: stationId });
  log(JSON.stringify(result, null, 2));
}

async function cmdStatus(opts) {
  const manifest = readJsonIfExists(opts.manifest);
  if (!manifest) { log('No manifest at ' + opts.manifest); return; }
  const counts = await withDb(async function (client) {
    const ids = manifest.tracks.map(function (t) { return t.uuid; });
    const r = await client.query("SELECT count(*)::int AS total, count(*) FILTER (WHERE audio_status = 'available')::int AS available, count(*) FILTER (WHERE audio_status = 'evicted')::int AS evicted FROM tracks");
    const m = await client.query("SELECT count(*)::int AS present, count(*) FILTER (WHERE audio_status = 'available')::int AS available, COALESCE(sum(audio_size_bytes), 0)::bigint AS bytes FROM tracks WHERE id = ANY($1::uuid[])", [ids]);
    return { all: r.rows[0], manifest_tracks: m.rows[0] };
  });
  log(JSON.stringify({ manifest: manifestSummary(manifest), database: counts }, null, 2));
}

async function fetchWithTimeout(url, init, timeoutMs) {
  const controller = new AbortController();
  const timer = setTimeout(function () { controller.abort(); }, timeoutMs || 10000);
  try {
    return await fetch(url, Object.assign({}, init || {}, { signal: controller.signal }));
  } finally {
    clearTimeout(timer);
  }
}

async function cmdVerify(opts) {
  const manifest = readJsonIfExists(opts.manifest);
  if (!manifest) throw new Error('Manifest not found: ' + opts.manifest);
  const issues = [];
  const notes = [];
  const manifestIds = manifest.tracks.map(function (t) { return t.uuid; });
  const db = await withDb(async function (client) {
    const allRes = await client.query("SELECT count(*)::int AS total_tracks, count(*) FILTER (WHERE audio_status = 'available')::int AS available_tracks, count(*) FILTER (WHERE audio_status = 'evicted')::int AS evicted_tracks, count(*) FILTER (WHERE audio_status = 'pending')::int AS pending_tracks, COALESCE(sum(audio_size_bytes) FILTER (WHERE audio_status = 'available'), 0)::bigint AS available_bytes, min(track_no)::int AS min_track_no, max(track_no)::int AS max_track_no FROM tracks");
    const dupNos = await client.query('SELECT track_no, count(*)::int AS c FROM tracks GROUP BY track_no HAVING count(*) > 1');
    const rowsRes = await client.query('SELECT id, track_no, station_id, title, caption, lyrics, vocal_style, language, tags, duration_sec::float8 AS duration_sec, seed, generation_params_json, storage_driver, storage_key, audio_codec, audio_size_bytes, audio_status, is_pinned, play_count, created_at FROM tracks WHERE id = ANY($1::uuid[])', [manifestIds]);
    const stationRes = await client.query('SELECT id, slug, max_tracks, max_storage_bytes FROM stations WHERE slug = $1', [DEFAULT_STATION_SLUG]);
    const scheduleRes = await client.query('SELECT schedule_version, updated_at FROM launch_schedule_state WHERE id = 1');
    const integrityRes = await client.query("SELECT (SELECT count(*)::int FROM launch_schedule_segments) AS schedule_segments, (SELECT count(*)::int FROM launch_upcoming) AS upcoming, (SELECT count(*)::int FROM launch_requests) AS launch_requests, (SELECT count(*)::int FROM launch_reports) AS launch_reports, (SELECT count(*)::int FROM song_requests) AS song_requests, (SELECT count(*)::int FROM play_queue_items) AS play_queue_items");
    const aceRes = await client.query("SELECT generation_params_json->>'ace_id' AS ace_id, count(*)::int AS c FROM tracks WHERE generation_params_json->>'source' = 'ace-music-local' GROUP BY 1 HAVING count(*) > 1");
    const manifestRows = rowsRes.rows.map(function (r) {
      return {
        id: r.id, track_no: Number(r.track_no), title: r.title, caption: r.caption, language: r.language,
        vocal_style: r.vocal_style, tags: r.tags, duration_sec: Number(r.duration_sec), lyrics: r.lyrics,
        audio_status: r.audio_status, storage_driver: r.storage_driver, storage_key: r.storage_key, audio_codec: r.audio_codec,
        audio_size_bytes: Number(r.audio_size_bytes), station_id: r.station_id,
        generation_params: r.generation_params_json, created_at: r.created_at,
      };
    });
    return { all: allRes.rows[0], duplicate_track_nos: dupNos.rows, rows: manifestRows, station: stationRes.rows[0] || null, duplicate_ace_ids: aceRes.rows, schedule_state: scheduleRes.rows[0] || null, integrity: integrityRes.rows[0] || null };
  });
  if (db.rows.length !== manifest.tracks.length) issues.push('Manifest tracks missing from DB: expected ' + manifest.tracks.length + ', found ' + db.rows.length);
  if (db.duplicate_track_nos.length > 0) issues.push('Duplicate track_no values: ' + JSON.stringify(db.duplicate_track_nos));
  if (db.duplicate_ace_ids.length > 0) issues.push('Duplicate imported ace_id values: ' + JSON.stringify(db.duplicate_ace_ids));
  const rowById = new Map(db.rows.map(function (r) { return [r.id, r]; }));
  const CJK = /[\u3400-\u9fff\u3040-\u30ff\uac00-\ud7af]/;
  const titles = new Set();
  const captions = new Set();
  const languageCounts = {};
  const vocalCounts = {};
  const familyCounts = {};
  let minTags = Infinity;
  let maxTags = 0;
  let totalOpusBytes = 0;
  let totalM4aBytes = 0;
  let availableInManifest = 0;
  let tagsOnlyAce = 0;
  let missingFacetCategory = 0;
  let badCjk = 0;
  let badCaptionSentence = 0;
  let artifactInPublicText = 0;
  let fileMissing = 0;
  let fileSizeMismatch = 0;
  const manifestByUuid = new Map(manifest.tracks.map(function (t) { return [t.uuid, t]; }));
  for (const mTrack of manifest.tracks) {
    const row = rowById.get(mTrack.uuid);
    familyCounts[mTrack.family] = (familyCounts[mTrack.family] || 0) + 1;
    if (!row) continue;
    if (row.audio_status === 'available') availableInManifest += 1;
    else issues.push('Manifest track not available: ' + row.id + ' (' + row.audio_status + ')');
    titles.add(row.title.toLowerCase());
    captions.add(row.caption.toLowerCase());
    languageCounts[row.language] = (languageCounts[row.language] || 0) + 1;
    vocalCounts[row.vocal_style || 'null'] = (vocalCounts[row.vocal_style || 'null'] || 0) + 1;
    if (!Array.isArray(row.tags) || row.tags.length < 8) issues.push('Too few tags on ' + row.id + ': ' + JSON.stringify(row.tags));
    const tagCount = Array.isArray(row.tags) ? row.tags.length : 0;
    if (tagCount < minTags) minTags = tagCount;
    if (tagCount > maxTags) maxTags = tagCount;
    if (JSON.stringify(row.tags) === JSON.stringify(['ace-music'])) tagsOnlyAce += 1;
    const categories = ['mood:', 'scene:', 'genre:', 'energy:', 'voice:', 'language:'];
    const tagsArr = Array.isArray(row.tags) ? row.tags : [];
    for (const cat of categories) {
      if (!tagsArr.some(function (t) { return String(t).startsWith(cat); })) { missingFacetCategory += 1; issues.push('Missing facet ' + cat + ' on ' + row.id); }
    }
    if (tagsArr.some(function (t) { return String(t) === 'ace-music'; })) issues.push('ace-music tag present on new row ' + row.id);
    if (CJK.test(row.title) || CJK.test(row.caption) || CJK.test(row.vocal_style || '') || tagsArr.some(function (t) { return CJK.test(String(t)); })) { badCjk += 1; issues.push('CJK text leaked on ' + row.id); }
    if (!row.caption.endsWith('.') || row.caption.slice(0, -1).includes('.') || row.caption.length < 39) { badCaptionSentence += 1; issues.push('Caption not a clean one-sentence English caption on ' + row.id + ': ' + row.caption); }
    if (/[#（(]|ace[-_ ]?music/i.test(row.title) || /[#（(]|ace[-_ ]?music/i.test(row.caption) || /#|ace[-_ ]?music/i.test(row.caption)) { artifactInPublicText += 1; issues.push('Artifact in public title/caption on ' + row.id); }
    if (row.vocal_style === 'instrumental') {
      if (row.language !== 'zxx') issues.push('Instrumental row language should be zxx: ' + row.id + ' ' + row.language);
    } else if (!row.vocal_style || !/vocal/.test(row.vocal_style) || !['zh', 'en'].includes(row.language)) {
      issues.push('Vocal row has inaccurate language/vocal_style: ' + row.id + ' ' + row.language + '/' + row.vocal_style);
    }
    const gp = row.generation_params || {};
    if (gp.source !== 'ace-music-local' || gp.ace_id !== mTrack.ace_id || gp.ace_original_caption !== mTrack.ace.raw_caption) issues.push('Provenance mismatch on ' + row.id);
    if (row.duration_sec <= 0 || Math.abs(row.duration_sec - mTrack.duration_sec) > 0.01) issues.push('Duration mismatch on ' + row.id + ': DB ' + row.duration_sec + ' manifest ' + mTrack.duration_sec);
    if (row.audio_codec !== 'opus' || row.storage_driver !== 'local' || row.storage_key !== 'tracks/' + db.station.id + '/' + row.id + '.opus') issues.push('Storage metadata mismatch on ' + row.id);
    if (row.lyrics !== null) issues.push('Unexpected lyrics on ' + row.id);
    if (!row.is_pinned || row.play_count < 0) { /* normal imported state is unpinned/0; no assertion */ }
    totalOpusBytes += row.audio_size_bytes;
    const m4aPath = path.join(CDN_DIR, row.id + '.m4a');
    const opusPath = path.join(AUDIO_DIR, db.station.id, row.id + '.opus');
    if (!fs.existsSync(m4aPath) || !fs.existsSync(opusPath)) { fileMissing += 1; issues.push('Missing audio file for ' + row.id); continue; }
    const m4aSize = fs.statSync(m4aPath).size;
    const opusSize = fs.statSync(opusPath).size;
    totalM4aBytes += m4aSize;
    if (!m4aPath.endsWith(mTrack.uuid + '.m4a') || opusSize !== row.audio_size_bytes || !mTrack.audio || m4aSize !== mTrack.audio.m4a.size_bytes || opusSize !== mTrack.audio.opus.size_bytes) {
      fileSizeMismatch += 1;
      issues.push('Audio file size mismatch for ' + row.id);
    }
  }
  if (titles.size !== manifest.tracks.length) issues.push('Duplicate new titles: unique=' + titles.size + ' of ' + manifest.tracks.length);
  if (captions.size !== manifest.tracks.length) notes.push('Caption uniqueness: unique=' + captions.size + ' of ' + manifest.tracks.length + ' (not required to be unique)');
  if (availableInManifest !== manifest.tracks.length) issues.push('Available manifest tracks=' + availableInManifest + ' of ' + manifest.tracks.length);
  if (tagsOnlyAce > 0) issues.push(tagsOnlyAce + ' new rows have ace-music-only tags');
  if (missingFacetCategory > 0) issues.push(missingFacetCategory + ' missing facet category findings');
  if (badCjk > 0) issues.push(badCjk + ' rows with CJK public metadata');
  if (badCaptionSentence > 0) issues.push(badCaptionSentence + ' captions failing one-sentence check');
  if (artifactInPublicText > 0) issues.push(artifactInPublicText + ' rows with caption/title artifacts');
  // File probes on a deterministic sample crossing all families.
  const sampleIndices = [];
  const sampleTargets = Math.min(opts.probeAll ? manifest.tracks.length : 10, manifest.tracks.length);
  if (opts.probeAll) { for (let i = 0; i < manifest.tracks.length; i += 1) sampleIndices.push(i); }
  else { for (let i = 0; i < sampleTargets; i += 1) sampleIndices.push(Math.floor((i * (manifest.tracks.length - 1)) / Math.max(1, sampleTargets - 1))); }
  const probes = [];
  for (const idx of sampleIndices) {
    const t = manifest.tracks[idx];
    const m4aPath = path.join(CDN_DIR, t.uuid + '.m4a');
    const opusPath = path.join(AUDIO_DIR, db.station.id, t.uuid + '.opus');
    try {
      const m4aProbe = await probeAudio(m4aPath);
      const opusProbe = await probeAudio(opusPath);
      validateProbe(m4aProbe, 'aac', t.duration_sec, t.uuid + '.m4a');
      validateProbe(opusProbe, 'opus', t.duration_sec, t.uuid + '.opus');
      probes.push({ uuid: t.uuid, ace_id: t.ace_id, family: t.family, title: t.title, language: t.language, vocal_style: t.vocal_style, duration_sec: t.duration_sec, m4a: m4aProbe, opus: opusProbe });
    } catch (err) {
      issues.push('Audio probe failed for ' + t.uuid + ': ' + err.message);
    }
  }
  // HTTP runtime checks against the local control plane.
  const apiBase = process.env.AI_RADIO_API_BASE || 'http://127.0.0.1:3300';
  const httpChecks = {};
  try {
    const libRes = await fetchWithTimeout(apiBase + '/v1/library?limit=1', { headers: { accept: 'application/json' } });
    const lib = await libRes.json();
    httpChecks.library_total = lib.total;
    httpChecks.library_status = libRes.status;
    if (libRes.status !== 200 || !Number.isInteger(lib.total)) issues.push('GET /v1/library did not return a total');
    if (lib.total < manifest.tracks.length) issues.push('/v1/library total ' + lib.total + ' is smaller than imported manifest count ' + manifest.tracks.length);
    const nowRes = await fetchWithTimeout(apiBase + '/v1/station/now', { headers: { accept: 'application/json' } });
    const now = await nowRes.json();
    httpChecks.station_now_status = nowRes.status;
    httpChecks.station_now_track = now.track ? { id: now.track.id, title: now.track.title, duration_sec: now.track.duration_sec, audio_path: now.track.audio_path, track_no: now.track.track_no } : null;
    if (nowRes.status !== 200 || !now.track) issues.push('GET /v1/station/now failed');
    const queryChecks = [];
    const queries = ['rainy night folk', 'neo-soul afternoon', 'synthwave neon', 'study instrumental', 'warm female vocal', 'City Pop'];
    for (const q of queries) {
      const qr = await fetchWithTimeout(apiBase + '/v1/library?limit=3&q=' + encodeURIComponent(q), { headers: { accept: 'application/json' } });
      const qj = await qr.json();
      queryChecks.push({ q: q, status: qr.status, total: qj.total === undefined ? null : qj.total, top: Array.isArray(qj.items) ? qj.items.slice(0, 2).map(function (i) { return { id: i.id, title: i.title }; }) : [] });
    }
    httpChecks.library_queries = queryChecks;
    if (queryChecks.some(function (x) { return x.status !== 200 || !(x.total > 0); })) notes.push('Some semantic library sample queries returned zero results (ranking may still be evolving in the service).');
    // Range checks through the control-plane CDN proxy for the current on-air track and a few new tracks.
    const rangeTargets = [];
    if (now.track && now.track.id) rangeTargets.push({ id: now.track.id, role: 'now_on_air' });
    for (const idx of [0, Math.floor(manifest.tracks.length / 2), manifest.tracks.length - 1]) {
      const t = manifest.tracks[idx];
      if (t && !rangeTargets.some(function (x) { return x.id === t.uuid; })) rangeTargets.push({ id: t.uuid, role: 'new_import' });
    }
    httpChecks.range = [];
    for (const target of rangeTargets) {
      const url = apiBase + '/tracks/' + target.id + '.m4a';
      try {
        const rr = await fetchWithTimeout(url, { headers: { Range: 'bytes=0-2047', accept: 'audio/mp4' } }, 15000);
        const buf = Buffer.from(await rr.arrayBuffer());
        const item = { id: target.id, role: target.role, status: rr.status, content_type: rr.headers.get('content-type'), content_range: rr.headers.get('content-range'), content_length: rr.headers.get('content-length'), bytes_received: buf.length, accepts_ranges: rr.headers.get('accept-ranges') };
        httpChecks.range.push(item);
        if (rr.status !== 206 || buf.length !== 2048) issues.push('Range request failed for ' + target.id + '.m4a: status ' + rr.status + ' bytes ' + buf.length);
      } catch (err) {
        httpChecks.range.push({ id: target.id, role: target.role, error: err.message });
        issues.push('Range request error for ' + target.id + ': ' + err.message);
      }
    }
    if (now.track && now.track.id) {
      const head = await fetchWithTimeout(apiBase + '/tracks/' + now.track.id + '.m4a', { method: 'HEAD' }, 15000);
      httpChecks.now_head = { id: now.track.id, status: head.status, content_type: head.headers.get('content-type'), content_length: head.headers.get('content-length'), accepts_ranges: head.headers.get('accept-ranges') };
      if (head.status !== 200) issues.push('HEAD /tracks/<now id>.m4a failed: ' + head.status);
    }
  } catch (err) {
    issues.push('HTTP runtime checks failed: ' + err.message);
  }
  const sampleMetadata = [];
  const pick = [0, Math.floor(manifest.tracks.length / 4), Math.floor(manifest.tracks.length / 2), Math.floor((manifest.tracks.length * 3) / 4), manifest.tracks.length - 1];
  for (const idx of pick) {
    const row = db.rows.find(function (r) { return r.id === manifest.tracks[idx].uuid; });
    if (row) sampleMetadata.push({ track_no: row.track_no, id: row.id, title: row.title, caption: row.caption, language: row.language, vocal_style: row.vocal_style, tags: row.tags, duration_sec: row.duration_sec, generation_params: { source: row.generation_params.source, ace_id: row.generation_params.ace_id, ace_original_caption: row.generation_params.ace_original_caption, ace_reported_language: row.generation_params.ace_reported_language } });
  }
  const report = {
    generated_at: new Date().toISOString(),
    manifest: opts.manifest,
    catalog_version: manifest.catalog_version,
    database: {
      station: db.station,
      total_tracks: Number(db.all.total_tracks),
      available_tracks: Number(db.all.available_tracks),
      evicted_tracks: Number(db.all.evicted_tracks),
      pending_tracks: Number(db.all.pending_tracks),
      available_bytes: Number(db.all.available_bytes),
      min_track_no: db.all.min_track_no === null ? null : Number(db.all.min_track_no),
      max_track_no: db.all.max_track_no === null ? null : Number(db.all.max_track_no),
      duplicate_track_nos: db.duplicate_track_nos,
      duplicate_ace_ids: db.duplicate_ace_ids,
      schedule_state: db.schedule_state,
      non_catalog_integrity_counts: db.integrity,
    },
    imported: {
      manifest_tracks: manifest.tracks.length,
      available_in_manifest: availableInManifest,
      manifest_opus_bytes: totalOpusBytes,
      manifest_m4a_bytes: totalM4aBytes,
      unique_titles: titles.size,
      unique_captions: captions.size,
      families: familyCounts,
      language_counts: languageCounts,
      vocal_style_counts: vocalCounts,
      tags_per_track_min: minTags === Infinity ? 0 : minTags,
      tags_per_track_max: maxTags,
      tags_only_ace_music: tagsOnlyAce,
      missing_facet_categories: missingFacetCategory,
      cjk_public_metadata_rows: badCjk,
      caption_one_sentence_failures: badCaptionSentence,
      public_text_artifact_rows: artifactInPublicText,
      file_missing: fileMissing,
      file_size_mismatch: fileSizeMismatch,
    },
    metadata_samples: sampleMetadata,
    audio_probe_samples: probes,
    http_checks: httpChecks,
    notes: notes,
    issues: issues,
    passed: issues.length === 0,
  };
  writeJsonAtomic(opts.report, report);
  log('Verification ' + (report.passed ? 'PASSED' : 'FAILED') + ' -> ' + opts.report);
  log(JSON.stringify({ database: report.database, imported: report.imported, passed: report.passed, issues_count: issues.length, notes: notes, issues: issues.slice(0, 20) }, null, 2));
  if (!report.passed) process.exitCode = 1;
}

function proportionalQuotas(candidateCounts, total) {
  const keys = FAMILIES.map(function (f) { return f.key; });
  const availableTotal = keys.reduce(function (s, k) { return s + (candidateCounts[k] || 0); }, 0);
  if (availableTotal < total) throw new Error('Only ' + availableTotal + ' eligible candidates for requested ' + total);
  const raw = {};
  const floors = {};
  let assigned = 0;
  for (const k of keys) {
    raw[k] = total * (candidateCounts[k] || 0) / availableTotal;
    floors[k] = Math.floor(raw[k]);
    assigned += floors[k];
  }
  const order = keys.slice().sort(function (a, b) { return (raw[b] - floors[b]) - (raw[a] - floors[a]); });
  let idx = 0;
  while (assigned < total) {
    const k = order[idx % order.length];
    if (floors[k] < (candidateCounts[k] || 0)) { floors[k] += 1; assigned += 1; }
    idx += 1;
    if (idx > 100000) throw new Error('Quota allocation failed');
  }
  return floors;
}

async function cmdTopUp(opts) {
  const manifest = readJsonIfExists(opts.manifest);
  if (!manifest) throw new Error('Manifest not found: ' + opts.manifest + ' (run plan/run first)');
  const desiredAdd = Math.max(0, Number(opts.add === undefined ? 10 : opts.add));
  if (!Number.isInteger(desiredAdd)) throw new Error('--add must be a non-negative integer');
  const scan = scanAce(opts.aceDir, {});
  const manifestAceIds = new Set(manifest.tracks.map(function (t) { return t.ace_id; }));
  const dbInfo = await withDb(async function (client) {
    const stationRes = await client.query('SELECT id, slug, max_tracks, max_storage_bytes FROM stations WHERE slug = $1', [DEFAULT_STATION_SLUG]);
    if (stationRes.rows.length !== 1) throw new Error('Station not found: ' + DEFAULT_STATION_SLUG);
    const station = stationRes.rows[0];
    const usageRes = await client.query("SELECT count(*)::int AS available_count, COALESCE(sum(audio_size_bytes), 0)::bigint AS available_bytes FROM tracks WHERE station_id = $1 AND audio_status = 'available'", [station.id]);
    const aceRes = await client.query("SELECT generation_params_json->>'ace_id' AS ace_id FROM tracks WHERE generation_params_json->>'ace_id' IS NOT NULL");
    const titleRes = await client.query('SELECT id, title, caption FROM tracks');
    const reserved = { titles: new Set(), captions: new Set() };
    for (const row of titleRes.rows) {
      if (row.title) reserved.titles.add(String(row.title).toLowerCase());
      if (row.caption) reserved.captions.add(String(row.caption).toLowerCase());
    }
    for (const t of manifest.tracks) {
      reserved.titles.add(String(t.title).toLowerCase());
      reserved.captions.add(String(t.caption).toLowerCase());
    }
    return {
      station: station, availableCount: Number(usageRes.rows[0].available_count), availableBytes: Number(usageRes.rows[0].available_bytes),
      knownAceIds: new Set(aceRes.rows.map(function (r) { return r.ace_id; })), reserved: reserved,
    };
  });
  const stationMaxTracks = Number(dbInfo.station.max_tracks);
  const stationMaxBytes = Number(dbInfo.station.max_storage_bytes);
  const globalMaxTracks = readServiceRuntimeNumber('GLOBAL_MAX_TRACKS', stationMaxTracks);
  const globalMaxBytes = readServiceRuntimeNumber('GLOBAL_MAX_STORAGE_BYTES', stationMaxBytes);
  const effectiveMaxTracks = Math.min(stationMaxTracks, globalMaxTracks);
  const effectiveMaxBytes = Math.min(stationMaxBytes, globalMaxBytes);
  const trackHeadroom = Math.max(0, effectiveMaxTracks - dbInfo.availableCount);
  const byteHeadroom = Math.max(0, effectiveMaxBytes - dbInfo.availableBytes);
  const avgOpusEstimate = 18000; // bytes/sec including container overhead
  const fresh = scan.candidates.filter(function (c) {
    return !manifestAceIds.has(c.aceId) && !dbInfo.knownAceIds.has(c.aceId);
  }).filter(function (c) {
    return (c.durationSec * avgOpusEstimate) <= byteHeadroom;
  }).sort(function (a, b) {
    if (b.mtimeMs !== a.mtimeMs) return b.mtimeMs - a.mtimeMs;
    return a.aceId < b.aceId ? -1 : a.aceId > b.aceId ? 1 : 0;
  });
  const take = Math.min(desiredAdd, trackHeadroom, fresh.length);
  log('Top-up: requested=' + desiredAdd + ' headroom_tracks=' + trackHeadroom + ' headroom_bytes=' + byteHeadroom + ' unimported_eligible=' + fresh.length + ' selected=' + take);
  if (opts.dryRun) {
    const previewReserved = { titles: new Set(dbInfo.reserved.titles), captions: new Set(dbInfo.reserved.captions) };
    const wouldSelect = fresh.slice(0, take).map(function (cand) {
      const family = FAMILY_BY_KEY.get(cand.familyKey);
      const metadata = allocateMetadata(family, cand, previewReserved);
      return { ace_id: cand.aceId, uuid: uuidV5(cand.aceId), family: cand.familyKey, title: metadata.title, language: metadata.language, vocal_style: metadata.vocal_style, duration_sec: cand.durationSec };
    });
    log(JSON.stringify({ dry_run: true, requested: desiredAdd, headroom_tracks: trackHeadroom, headroom_bytes: byteHeadroom, effective_max_tracks: effectiveMaxTracks, effective_max_bytes: effectiveMaxBytes, available_tracks: dbInfo.availableCount, unimported_eligible: fresh.length, would_select: wouldSelect }, null, 2));
    return;
  }
  if (take === 0) {
    if (trackHeadroom <= 0) log('No capacity headroom; catalog left unchanged. Raise station/global capacity before adding more.');
    return;
  }
  const newRecords = [];
  for (const cand of fresh.slice(0, take)) {
    const family = FAMILY_BY_KEY.get(cand.familyKey);
    const metadata = allocateMetadata(family, cand, dbInfo.reserved);
    const record = makeTrackRecord(family, cand, metadata);
    record.imported_by = 'top-up';
    record.imported_at = new Date().toISOString();
    newRecords.push(record);
  }
  manifest.tracks.push.apply(manifest.tracks, newRecords);
  manifest.updated_at = new Date().toISOString();
  writeJsonAtomic(opts.manifest, manifest);
  const stageResult = await stageTracks(manifest, opts.manifest, newRecords, opts);
  if (stageResult.failed.length > 0) {
    const failedIds = new Set(stageResult.failed.map(function (f) { return f.uuid; }));
    manifest.tracks = manifest.tracks.filter(function (t) { return !failedIds.has(t.uuid); });
    manifest.updated_at = new Date().toISOString();
    writeJsonAtomic(opts.manifest, manifest);
    log('Top-up staging failed for ' + stageResult.failed.length + ' track(s); removed them from the manifest and did not apply.');
    process.exitCode = 1;
    return;
  }
  const applyResult = await applyTracksToDb(manifest, { stationId: dbInfo.station.id });
  log('Top-up applied ' + newRecords.length + ' new track(s).');
  log(JSON.stringify(applyResult, null, 2));
}

function printHelp() {
  log('Usage: node scripts/launch/import-ace-catalog.mjs <command> [options]');
  log('');
  log('Commands:');
  log('  plan       Select and freeze the initial 500 locale ACE tracks into the manifest (idempotent).');
  log('  stage      Transcode manifest tracks into CDN m4a + audio-store opus (idempotent, resumable).');
  log('  apply      Atomically insert/update staged manifest tracks in Postgres as available.');
  log('  run        plan + stage + apply (initial import).');
  log('  top-up     Add new unimported completed tracks within capacity headroom, stage and apply.');
  log('  verify     Verify DB/file/HTTP invariants and write verification.json.');
  log('  status     Print manifest/database summary.');
  log('');
  log('Options:');
  log('  --manifest <path>   Manifest path (default tmp/ai-radio/round3-catalog/manifest.json)');
  log('  --report <path>     verify report path (default tmp/ai-radio/round3-catalog/verification.json)');
  log('  --ace-dir <path>    ACE versions directory (default ~/.local/share/acemusic/outputs/versions)');
  log('  --jobs <n>          Parallel ffmpeg transcode jobs for stage (default 6)');
  log('  --add <n>           top-up: maximum tracks to add this run (default 10; capped by headroom)');
  log('  --probe-all         verify: ffprobe every manifest track instead of a deterministic sample');
  log('  --dry-run           top-up: report what would be selected without changing manifest/files/DB');
  log('  --limit 500         plan: initial target must be 500 for this frozen selection');
  log('');
  log('DB env: AI_RADIO_DATABASE_URL or POSTGRES_HOST/POSTGRES_PORT/POSTGRES_USER/POSTGRES_PASSWORD/POSTGRES_DB.');
  log('Local default: 127.0.0.1:55433, user postgres, db ai_radio; Docker fallback reads the dev DB password without printing it.');
}

function parseCli(argv) {
  const command = argv[0];
  if (!command || command === '--help' || command === '-h' || command === 'help') {
    printHelp();
    return { command: null, opts: {} };
  }
  const opts = {
    manifest: DEFAULT_MANIFEST,
    report: DEFAULT_REPORT,
    aceDir: DEFAULT_ACE_DIR,
    jobs: Number(process.env.AI_RADIO_CATALOG_JOBS || 6),
    add: 10,
    probeAll: false,
    force: false,
    dryRun: false,
    limit: 500,
  };
  for (let i = 1; i < argv.length; i += 1) {
    const arg = argv[i];
    function takeValue() {
      const value = argv[i + 1];
      if (value === undefined) throw new Error(arg + ' requires a value');
      i += 1;
      return value;
    }
    switch (arg) {
      case '--manifest': opts.manifest = path.resolve(takeValue()); break;
      case '--report': opts.report = path.resolve(takeValue()); break;
      case '--ace-dir': opts.aceDir = path.resolve(takeValue()); break;
      case '--jobs': opts.jobs = Number(takeValue()); break;
      case '--add': opts.add = Number(takeValue()); break;
      case '--limit': opts.limit = Number(takeValue()); break;
      case '--probe-all': opts.probeAll = true; break;
      case '--force': opts.force = true; break;
      case '--dry-run': opts.dryRun = true; break;
      case '--help': case '-h': printHelp(); return { command: null, opts: opts };
      default: throw new Error('Unknown argument: ' + arg);
    }
  }
  if (!Number.isInteger(opts.jobs) || opts.jobs < 1 || opts.jobs > 32) throw new Error('--jobs must be an integer 1..32');
  if (!Number.isInteger(opts.add) || opts.add < 0) throw new Error('--add must be a non-negative integer');
  if (command === 'plan' && opts.limit !== 500) throw new Error('Initial plan selection is defined for the frozen 500-track catalog; got --limit ' + opts.limit);
  return { command: command, opts: opts };
}

async function main() {
  const parsed = parseCli(process.argv.slice(2));
  if (!parsed.command) return;
  const opts = parsed.opts;
  switch (parsed.command) {
    case 'plan': await cmdPlan(opts); break;
    case 'stage': await cmdStage(opts); break;
    case 'apply': await cmdApply(opts); break;
    case 'run':
      await cmdPlan(opts);
      await cmdStage(opts);
      if (process.exitCode) return;
      await cmdApply(opts);
      break;
    case 'top-up': await cmdTopUp(opts); break;
    case 'verify': await cmdVerify(opts); break;
    case 'status': await cmdStatus(opts); break;
    default: throw new Error('Unknown command: ' + parsed.command);
  }
}

main().catch(function (err) {
  console.error('ERROR: ' + (err && err.message ? err.message : String(err)));
  process.exitCode = 1;
});
